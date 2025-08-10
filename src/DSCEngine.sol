// SPDX-License-Identifier: MIT

pragma solidity ^0.8.17;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {DecentralizedStableCoin} from "./DecentralizedStableCoin.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

contract DSCEngine is ReentrancyGuard {
    error DSCEngine_AmountMustBeMoreThanZero();
    error DSCEngine_AddressCantBeZero();
    error DSCEngine_CollateralTokenNotAllowed();
    error DSCEngine_AllowdTokenArrayLengthShouldBeEqualToPriceFeedArrayLength();
    error DSCEngine_TransferFailed();
    error DSCEngine_MintFailed();
    error DSCEngine_HealthFactorIsOk();
    error DSCEngine_HealthFactorNotImproved();
    error DSCEngine_BrokenHealFactor(uint256 userHealthFactor);

    DecentralizedStableCoin private immutable i_decentralizedStableCoin;

    uint256 private constant ADDITONAL_PRICE_FEED_PRECISION = 1e10;
    uint256 private constant PRECISION = 1e18;
    uint256 private constant LIQUIDATION_THRESHOLD = 50; // This means you need to be 200% over-collateralized
    uint256 private constant LIQUIDATION_PRECISION = 100;
    uint256 private constant LIQUIDATION_BONUS = 10;
    uint256 private constant MIN_HEALTH_FACTOR = 1e18;

    mapping(address collateralTokenAddr => address priceFeedAddr) private s_priceFeedsAddr;
    mapping(address depositor => mapping(address collateralAddr => uint256 _amount)) private s_collateralDeposited;
    mapping(address user => uint256 dscMintAmount) private s_mintedAmount;
    address[] private s_collateralTokens;

    event CollateralDeposited(address indexed user, address indexed token, uint256 indexed amount);
    event CollateralRedeemed(address indexed from, address indexed to, address indexed token, uint256 amount);

    modifier moreThanZero(uint256 _amount) {
        if (_amount <= 0) {
            revert DSCEngine_AmountMustBeMoreThanZero();
        }
        _;
    }

    modifier addressCantBeZero(address _addr) {
        if (address(0) == _addr) {
            revert DSCEngine_AddressCantBeZero();
        }
        _;
    }

    modifier isAllowedToken(address _tokenAddr) {
        if (address(0) == s_priceFeedsAddr[_tokenAddr]) {
            revert DSCEngine_CollateralTokenNotAllowed();
        }
        _;
    }

    constructor(address[] memory _tokenAddrArr, address[] memory _priceFeedsArr, address _decentralizedStableCoin) {
        if (_tokenAddrArr.length != _priceFeedsArr.length) {
            revert DSCEngine_AllowdTokenArrayLengthShouldBeEqualToPriceFeedArrayLength();
        }
        for (uint256 i = 0; i < _tokenAddrArr.length; i++) {
            s_priceFeedsAddr[_tokenAddrArr[i]] = _priceFeedsArr[i];
            s_collateralTokens.push(_tokenAddrArr[i]);
        }
        i_decentralizedStableCoin = DecentralizedStableCoin(_decentralizedStableCoin);
    }

    function depositCollateralAndMintDsc(address tokenCollateralAddr, uint256 collateralAmount, uint256 amountDscMint)
        external
    {
        depositCollateral(tokenCollateralAddr, collateralAmount);
        mintDsc(amountDscMint);
    }

    function depositCollateral(address tokenCollateralAddr, uint256 amount)
        public
        moreThanZero(amount)
        addressCantBeZero(tokenCollateralAddr)
        isAllowedToken(tokenCollateralAddr)
        nonReentrant
    {
        s_collateralDeposited[msg.sender][tokenCollateralAddr] += amount;
        emit CollateralDeposited(msg.sender, tokenCollateralAddr, amount);
        bool success = IERC20(tokenCollateralAddr).transferFrom(msg.sender, address(this), amount);
        if (!success) {
            revert DSCEngine_TransferFailed();
        }
    }

    function redeemCollateralForDsc(address tokenCollateralAddr, uint256 collateralAmount, uint256 dscAmountToBurn)
        public
        moreThanZero(collateralAmount)
        isAllowedToken(tokenCollateralAddr)
    {
        _burnDsc(dscAmountToBurn, msg.sender, msg.sender);
        _redeemCollateral(tokenCollateralAddr, collateralAmount, msg.sender, msg.sender); //quetion?
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    function redeemCollateral(address tokenCollateralAddr, uint256 redeemCollateralAmount)
        public
        moreThanZero(redeemCollateralAmount)
        addressCantBeZero(tokenCollateralAddr)
        isAllowedToken(tokenCollateralAddr)
        nonReentrant
    {
        _redeemCollateral(tokenCollateralAddr, redeemCollateralAmount, msg.sender, msg.sender);
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    function mintDsc(uint256 mintAmount) public {
        s_mintedAmount[msg.sender] += mintAmount;
        _revertIfHealthFactorIsBroken(msg.sender);
        bool success = i_decentralizedStableCoin.mint(msg.sender, mintAmount);
        if (!success) {
            revert DSCEngine_MintFailed();
        }
    }

    /*
    * this method may double minus user dsc
    */
    function burnDsc(uint256 dscAmount) public moreThanZero(dscAmount) {
        _burnDsc(dscAmount, msg.sender, msg.sender);
    }

    function liquidate(address collateral, address user, uint256 debtToCover)
        external
        moreThanZero(debtToCover)
        isAllowedToken(collateral)
        nonReentrant
    {
        uint256 startHealthFactor = _healthFactor(user);
        if (startHealthFactor >= MIN_HEALTH_FACTOR) {
            revert DSCEngine_HealthFactorIsOk();
        }
        uint256 tokenAmountFromDebtCover = getTokenAmountFromUSD(collateral, debtToCover);
        uint256 bonusCollateral = (tokenAmountFromDebtCover * LIQUIDATION_BONUS) / LIQUIDATION_PRECISION;
        _redeemCollateral(collateral, tokenAmountFromDebtCover + bonusCollateral, user, msg.sender);
        _burnDsc(debtToCover, user, msg.sender);
        uint256 endHealthFactor = _healthFactor(user);
        if (startHealthFactor >= endHealthFactor) {
            revert DSCEngine_HealthFactorNotImproved();
        }
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    function getTokenAmountFromUSD(address collateral, uint256 debtToCover)
        public
        view
        returns (uint256 tokenAmountFromDebtCover)
    {
        AggregatorV3Interface priceFeed = AggregatorV3Interface(s_priceFeedsAddr[collateral]);
        (, int256 price,,,) = priceFeed.latestRoundData();
        return ((debtToCover * PRECISION) / (uint256(price) * ADDITONAL_PRICE_FEED_PRECISION));
    }

    function getHealthFactor(address user) public view returns (uint256) {
        return _healthFactor(user);
    }

    function getTotalCollateralValueInUSD(address user) public view returns (uint256 totalCollateralInUSD) {
        uint256 collateralTokensLength = s_collateralTokens.length;
        for (uint256 i = 0; i < collateralTokensLength; i++) {
            address token = s_collateralTokens[i];
            uint256 amount = s_collateralDeposited[user][token];
            if (amount == 0) {
                continue;
            }
            totalCollateralInUSD += _getSingleCollateralValueInUSD(token, amount);
        }
    }

    function getUSDValue(address tokenAddr, uint256 amount) external view returns (uint256) {
        return _getSingleCollateralValueInUSD(tokenAddr, amount);
    }

    function getAccountInfo(address user)
        external
        view
        returns (uint256 totalDSCMinted, uint256 totalCollateralInUSD)
    {
        return _getAccountInfo(user);
    }

    function calculateHealthFactor(
        uint256 totalDscMinted,
        uint256 collateralValueInUsd
    )
        external
        pure
        returns (uint256)
    {
        return _calculateHealthFactor(totalDscMinted, collateralValueInUsd);
    }

    function _healthFactor(address user) private view returns (uint256) {
        (uint256 totalDscMinted, uint256 collateralValueInUSD) = _getAccountInfo(user);
        return _calculateHealthFactor(totalDscMinted, collateralValueInUSD);
    }

    function _burnDsc(uint256 dscAmount, address onBehalfOf, address dscFrom) private {
        s_mintedAmount[onBehalfOf] -= dscAmount;
        bool success = i_decentralizedStableCoin.transferFrom(dscFrom, address(this), dscAmount);
        if (!success) {
            revert DSCEngine_TransferFailed();
        }
        i_decentralizedStableCoin.burn(dscAmount);
    }

    function _redeemCollateral(address tokenCollater, uint256 redeemCollateralAmount, address from, address to)
        private
    {
        s_collateralDeposited[from][tokenCollater] -= redeemCollateralAmount;
        emit CollateralRedeemed(from, to, tokenCollater, redeemCollateralAmount);
        bool success = IERC20(tokenCollater).transfer(to, redeemCollateralAmount);
        if (!success) {
            revert DSCEngine_TransferFailed();
        }
    }

    function _getAccountInfo(address user)
        private
        view
        returns (uint256 totalDSCMinted, uint256 totalCollateralInUSD)
    {
        totalDSCMinted = s_mintedAmount[user];
        totalCollateralInUSD = getTotalCollateralValueInUSD(user);
    }

    function _getSingleCollateralValueInUSD(address token, uint256 amount)
        private
        view
        returns (uint256 singleCollateralValueInUSD)
    {
        AggregatorV3Interface aggregatorV3Interface = AggregatorV3Interface(s_priceFeedsAddr[token]);
        (, int256 price,,,) = aggregatorV3Interface.latestRoundData();
        singleCollateralValueInUSD = ((uint256(price) * ADDITONAL_PRICE_FEED_PRECISION) * amount) / PRECISION;
    }

    function _revertIfHealthFactorIsBroken(address user) internal view {
        uint256 userHealthFactor = _healthFactor(user);
        if (userHealthFactor < MIN_HEALTH_FACTOR) {
            revert DSCEngine_BrokenHealFactor(userHealthFactor);
        }
    }

    function _calculateHealthFactor(
        uint256 totalDscMinted,
        uint256 collateralValueInUsd
    )
        internal
        pure
        returns (uint256)
    {
        if (totalDscMinted == 0) return type(uint256).max;
        uint256 collateralAdjustedForThreshold = (collateralValueInUsd * LIQUIDATION_THRESHOLD) / LIQUIDATION_PRECISION;
        return (collateralAdjustedForThreshold * PRECISION) / totalDscMinted;
    }

    function getCollateralBalanceOfUser(address user, address token) external view returns (uint256) {
        return s_collateralDeposited[user][token];
    }

    function getPrecision() external pure returns (uint256) {
        return PRECISION;
    }

    function getAdditionalFeedPrecision() external pure returns (uint256) {
        return ADDITONAL_PRICE_FEED_PRECISION;
    }

    function getLiquidationThreshold() external pure returns (uint256) {
        return LIQUIDATION_THRESHOLD;
    }

    function getLiquidationBonus() external pure returns (uint256) {
        return LIQUIDATION_BONUS;
    }

    function getLiquidationPrecision() external pure returns (uint256) {
        return LIQUIDATION_PRECISION;
    }

    function getMinHealthFactor() external pure returns (uint256) {
        return MIN_HEALTH_FACTOR;
    }

    function getCollateralTokens() external view returns (address[] memory) {
        return s_collateralTokens;
    }

    function getDsc() external view returns (address) {
        return address(i_decentralizedStableCoin);
    }

    function getCollateralTokenPriceFeed(address token) external view returns (address) {
        return s_priceFeedsAddr[token];
    }
}
