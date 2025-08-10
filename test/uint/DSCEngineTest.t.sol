// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console, Vm} from "forge-std/Test.sol";
import {DeployDsc} from "../../script/DeployDSC.s.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {ERC20Mock} from "../mock/ERC20Mock.sol";
import {MockV3Aggregator} from "../mock/MockV3Aggregator.sol";

contract DSCEngineTest is Test {
    DSCEngine dsce;
    DecentralizedStableCoin dsc;
    HelperConfig config;
    address weth;
    address wethPriceFeed;

    address USER = makeAddr("User");
    address LIQUIDATOR = makeAddr("Liquidator");

    uint256 public constant AMOUNT_ETH_100 = 100 ether;
    uint256 public constant AMOUNT_ETH_10 = 10 ether;
    uint256 public constant AMOUNT_ETH_5 = 5 ether;
    uint256 public constant AMOUNT_DSC_10000 = 10000 ether;
    uint256 public constant AMOUNT_DSC_5000 = 5000 ether;
    uint256 public constant AMOUNT_DSC_20000 = 20000 ether;

    function setUp() public {
        DeployDsc deployer = new DeployDsc();
        (dsc, dsce, config) = deployer.run();
        (wethPriceFeed,, weth,,) = config.networkConfig();
        ERC20Mock(weth).mint(USER, AMOUNT_ETH_100);
        ERC20Mock(weth).mint(LIQUIDATOR, AMOUNT_ETH_100);
    }

    function testGetSingleCollateralValueInUSD() public view {
        uint256 ethAmount = 15e18;
        uint256 expectUSDValue = 30000e18;
        uint256 actualValue = dsce.getUSDValue(weth, ethAmount);
        assertEq(expectUSDValue, actualValue);
    }

    function testRevertIfCollateralZero() public {
        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine_AmountMustBeMoreThanZero.selector);
        dsce.depositCollateral(weth, 0);
        vm.stopPrank();
    }

    function testRevertAddressCantBeZero() public {
        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine_AddressCantBeZero.selector);
        dsce.depositCollateral(address(0), 2);
        vm.stopPrank();
    }

    function testRevertNotAllowedToken() public {
        address mockERC20Addr = makeAddr("5");
        console.log("mockERC20Addr:", mockERC20Addr);
        vm.expectRevert(DSCEngine.DSCEngine_CollateralTokenNotAllowed.selector);
        dsce.depositCollateral(mockERC20Addr, 2);
    }

    function testDepositCollaterSuccess() public {
        vm.startPrank(USER);
        bool approveFlag = ERC20Mock(weth).approve(address(dsce), AMOUNT_ETH_10);
        console.log("approveFlag:", approveFlag);
        // vm.expectEmit(true,true,true,false);
        vm.recordLogs();
        // emit DSCEngine.CollateralDeposited(USER,address(dsc),AMOUNT_ETH_10);
        dsce.depositCollateral(address(weth), AMOUNT_ETH_10);
        vm.stopPrank();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 depositeEventHash = keccak256("CollateralDeposited(address,address,uint256)");
        assertEq(logs[0].topics[0], depositeEventHash);
        assertEq(address(uint160(uint256(logs[0].topics[1]))), USER);
        assertEq(address(uint160(uint256(logs[0].topics[2]))), weth);
        assertEq(uint256(logs[0].topics[3]), AMOUNT_ETH_10);
    }

    function testGetUSDValue() public view {
        uint256 valueInUSD = dsce.getUSDValue(weth, AMOUNT_ETH_10);
        console.log("valueInUSD:", valueInUSD);
    }

    function testDepositCollateralAndMintDsc() public {
        vm.startPrank(USER);
        bool approveFlag = ERC20Mock(weth).approve(address(dsce), AMOUNT_ETH_10);
        console.log("approveFlag:", approveFlag);
        // vm.expectRevert(DSCEngine.DSCEngine_BrokenHealFactor.selector);
        dsce.depositCollateralAndMintDsc(weth, AMOUNT_ETH_10, AMOUNT_DSC_10000);
        vm.stopPrank();
    }

    function testRevertIfHealthFactorIsBroken() public {
        vm.startPrank(USER);
        bool approveFlag = ERC20Mock(weth).approve(address(dsce), AMOUNT_ETH_10);
        console.log("approveFlag:", approveFlag);
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine_BrokenHealFactor.selector, 5e17));
        dsce.depositCollateralAndMintDsc(weth, AMOUNT_ETH_10, AMOUNT_DSC_20000);
        vm.stopPrank();
    }

    function testBurnDsc() public {
        vm.startPrank(USER);
        bool approveFlag = ERC20Mock(weth).approve(address(dsce), AMOUNT_ETH_10);
        console.log("approveFlag:", approveFlag);
        dsce.depositCollateralAndMintDsc(weth, AMOUNT_ETH_10, AMOUNT_DSC_5000);
        (uint256 totalDSCMinted,uint256 totalCollateralValueInUsd) = dsce.getAccountInfo(USER);
        console.log("user:%s have %d after depositCollateralAndMintDsc", USER, totalDSCMinted);
        console.log("totalCollateralValueInUsd:",totalCollateralValueInUsd);
        console.log("weth dsce balance:",ERC20Mock(weth).balanceOf(address(dsce)));
        approveFlag = dsc.approve(address(dsce), AMOUNT_DSC_5000);
        console.log("approveFlag:", approveFlag);
        dsce.redeemCollateralForDsc(weth,1 ether, 200 ether);
        (totalDSCMinted,totalCollateralValueInUsd) = dsce.getAccountInfo(USER);
        console.log("user:%s have %d after depositCollateralAndMintDsc", USER, totalDSCMinted);
        console.log("totalCollateralValueInUsd:",totalCollateralValueInUsd);
        console.log("weth dsce balance:",ERC20Mock(weth).balanceOf(address(dsce)));
        vm.stopPrank();
    }

    function testRevertHealthFactorIsOk() public {
        vm.startPrank(USER);
        bool approveFlag = ERC20Mock(weth).approve(address(dsce), AMOUNT_ETH_10);
        console.log("approveFlag:", approveFlag);
        dsce.depositCollateralAndMintDsc(weth, AMOUNT_ETH_10, AMOUNT_DSC_5000);
        uint256 healthFactor = dsce.getHealthFactor(USER);
        assertEq(healthFactor,2 ether);
        console.log("User health factor:", healthFactor);
        vm.expectRevert(DSCEngine.DSCEngine_HealthFactorIsOk.selector);
        dsce.liquidate(weth,USER,AMOUNT_DSC_5000);
        vm.stopPrank();
    }

    function testLiquidate() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(dsce), AMOUNT_ETH_5);
        dsce.depositCollateralAndMintDsc(weth, AMOUNT_ETH_5, AMOUNT_DSC_5000);
        vm.stopPrank();

        int256 updatedWethPrice = 1800e8;
        MockV3Aggregator(wethPriceFeed).updateAnswer(updatedWethPrice);
        uint256 healthFactor = dsce.getHealthFactor(USER);
        console.log("healFactor after updated price:",healthFactor);
        ERC20Mock(weth).mint(LIQUIDATOR,AMOUNT_DSC_5000);

        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(dsce), AMOUNT_DSC_5000);
        dsce.depositCollateralAndMintDsc(weth,AMOUNT_ETH_10,AMOUNT_DSC_5000);
        dsc.approve(address(dsce),AMOUNT_DSC_5000);
        dsce.liquidate(weth,USER,AMOUNT_DSC_5000);
        vm.stopPrank();
    }
}
