// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IPresale} from "../interfaces/IPresale.sol";
import {PresaleConfig} from "./PresaleConfig.sol";

/// @title PresaleLimits
/// @notice Per-wallet rules: blacklist and USD minimum/maximum. Owns `isBlacklisted` and `usdContributed`.
abstract contract PresaleLimits is PresaleConfig {
    /// @inheritdoc IPresale
    mapping(address => bool) public isBlacklisted;

    /// @inheritdoc IPresale
    mapping(address => uint256) public usdContributed;

    /// @dev Changes a user's blacklist status and emits `Blacklisted`.
    function _setBlacklisted(address user_, bool status_) internal {
        isBlacklisted[user_] = status_;
        emit Blacklisted(user_, status_);
    }

    /// @dev Stores a wallet's cumulative USD after a purchase.
    function _recordContribution(address user_, uint256 newTotal_) internal {
        usdContributed[user_] = newTotal_;
    }

    /// @dev Checks the minimum purchase and the cumulative per-wallet maximum.
    /// @return used Wallet's previous cumulative USD.
    function _checkWalletLimits(address user_, uint256 usdValue_) internal view returns (uint256 used) {
        if (usdValue_ < minBuyUsd) revert BelowMinBuy(usdValue_, minBuyUsd);
        used = usdContributed[user_];
        if (used + usdValue_ > maxPerWalletUsd) revert WalletLimitExceeded(usdValue_, maxPerWalletUsd - used);
    }
}
