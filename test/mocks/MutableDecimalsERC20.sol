// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Test ERC-20 whose decimals change after deployment (hostile token or badly upgraded proxy).
contract MutableDecimalsERC20 is ERC20 {
    uint8 private _decimals;

    constructor(uint8 decimals_) ERC20("Mutable", "MUT") {
        _decimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function setDecimals(uint8 decimals_) external {
        _decimals = decimals_;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
