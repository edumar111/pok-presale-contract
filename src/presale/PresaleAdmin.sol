// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {SafeERC20, IERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IPresale} from "../interfaces/IPresale.sol";
import {IPresaleClaim} from "../interfaces/IPresaleClaim.sol";
import {PresaleClaim} from "./PresaleClaim.sol";
import {PresaleLimits} from "./PresaleLimits.sol";
import {PresalePhases} from "./PresalePhases.sol";

/// @title PresaleAdmin
/// @notice Owner actions. The owner can never withdraw the amount owed to buyers or block the claim.
abstract contract PresaleAdmin is Ownable2Step, Pausable, PresalePhases, PresaleLimits, PresaleClaim {
    using SafeERC20 for IERC20;

    /// @inheritdoc IPresale
    function blackList(address user_) external onlyOwner {
        _setBlacklisted(user_, true);
    }

    /// @inheritdoc IPresale
    function removeBlacklist(address user_) external onlyOwner {
        _setBlacklisted(user_, false);
    }

    /// @inheritdoc IPresaleClaim
    function setClaimStart(uint256 ts_) external onlyOwner {
        _setClaimStart(ts_);
    }

    /// @inheritdoc IPresale
    function pause() external onlyOwner {
        _pause();
    }

    /// @inheritdoc IPresale
    function unpause() external onlyOwner {
        _unpause();
    }

    /// @inheritdoc IPresale
    function withdrawUnsold() external onlyOwner nonReentrant {
        _requireSaleEnded();

        uint256 balance = _saleTokenBalance();
        uint256 owed = totalSold - totalClaimed;
        // defensive: if the balance does not cover the amount owed, nothing is withdrawable (no underflow panic)
        uint256 amount = balance > owed ? balance - owed : 0;
        if (amount == 0) revert NothingToWithdraw();

        IERC20(saleTokenAddress).safeTransfer(msg.sender, amount);
        emit UnsoldWithdrawn(msg.sender, amount);
    }

    /// @inheritdoc IPresale
    function emergencyERC20Withdraw(address tokenAddress_, uint256 amount_) external onlyOwner nonReentrant {
        if (tokenAddress_ == saleTokenAddress) revert SaleTokenNotWithdrawable();
        IERC20(tokenAddress_).safeTransfer(msg.sender, amount_);
        emit EmergencyWithdraw(tokenAddress_, amount_);
    }
}
