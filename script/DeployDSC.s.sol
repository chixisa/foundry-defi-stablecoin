// SPDX-License-Identifier: MIT

pragma solidity ^0.8.17;

import {Script} from "forge-std/Script.sol";
import {DecentralizedStableCoin} from "../src/DecentralizedStableCoin.sol";
import {DSCEngine} from "../src/DSCEngine.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

contract DeployDsc is Script {
    address[] public tokenAddressArr;
    address[] public priceFeedAddrArr;
    function run() public returns (DecentralizedStableCoin, DSCEngine, HelperConfig) {
        HelperConfig helperConfig = new HelperConfig();
        (address wethUsdPriceFeed, address wbtcUsdPriceFeedaddress, address weth, address wbtc,) =
            helperConfig.networkConfig();
        tokenAddressArr = [weth, wbtc];
        priceFeedAddrArr = [wethUsdPriceFeed, wbtcUsdPriceFeedaddress];
        vm.startBroadcast();
        DecentralizedStableCoin decentralizedStableCoin = new DecentralizedStableCoin();
        DSCEngine dscEngine = new DSCEngine(tokenAddressArr, priceFeedAddrArr, address(decentralizedStableCoin));
        decentralizedStableCoin.transferOwnership(address(dscEngine));
        vm.stopBroadcast();
        return (decentralizedStableCoin, dscEngine, helperConfig);
    }
}
