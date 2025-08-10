// SPDX-License-Identifier: MIT

pragma solidity ^0.8.17;

import {ERC20Burnable, ERC20} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract DecentralizedStableCoin is ERC20Burnable, Ownable {
    error DecentralizedStableCoin_AmountMustBeMoreThanZero();
    error DecentralizedStableCoin_BurnAmountMustExceedsBalance();
    error DecentralizedStableCoin_ReceiverAddressCantBeZero();

    constructor() ERC20("DecentralizedStableCoin", "DSC") Ownable(msg.sender) {}

    function burn(uint256 _amount) public override onlyOwner {
        if (_amount <= 0) {
            revert DecentralizedStableCoin_AmountMustBeMoreThanZero();
        }
        uint256 balance = balanceOf(_msgSender());
        if (balance < _amount) {
            revert DecentralizedStableCoin_BurnAmountMustExceedsBalance();
        }
        super.burn(_amount);
    }

    function mint(address to, uint256 _amount) public onlyOwner returns (bool) {
        if (_amount <= 0) {
            revert DecentralizedStableCoin_AmountMustBeMoreThanZero();
        }
        if (to == address(0)) {
            revert DecentralizedStableCoin_ReceiverAddressCantBeZero();
        }
        _mint(to, _amount);
        return true;
    }
}
