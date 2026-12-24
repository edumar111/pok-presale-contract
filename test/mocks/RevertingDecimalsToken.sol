// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Contract whose `decimals()` always reverts (a "stable" that does not comply with IERC20Metadata).
contract RevertingDecimalsToken {
    error NoDecimals();

    function decimals() external pure returns (uint8) {
        revert NoDecimals();
    }
}
