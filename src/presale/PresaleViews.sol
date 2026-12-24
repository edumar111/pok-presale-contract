// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IPresale, PRESALE_PHASES_COUNT} from "../interfaces/IPresale.sol";
import {PresaleClaim} from "./PresaleClaim.sol";
import {PresaleLimits} from "./PresaleLimits.sol";
import {PresalePhases} from "./PresalePhases.sol";
import {PresalePricing} from "./PresalePricing.sol";

/// @title PresaleViews
/// @notice Aggregated reads for the dApp: quotes, sale status and user information.
abstract contract PresaleViews is Pausable, PresalePricing, PresalePhases, PresaleLimits, PresaleClaim {
    /// @inheritdoc IPresale
    function quoteStable(address tokenUsedToBuy_, uint256 amount_) external view returns (Quote memory) {
        return _quote(_stableUsdValue(tokenUsedToBuy_, amount_));
    }

    /// @inheritdoc IPresale
    function quoteEther(uint256 weiAmount_) external view returns (Quote memory) {
        return _quote(_etherUsdValue(weiAmount_));
    }

    /// @inheritdoc IPresale
    function saleStatus() external view returns (SaleStatus memory) {
        Phase[PRESALE_PHASES_COUNT] memory phasesOut;
        for (uint256 i; i < PRESALE_PHASES_COUNT; i++) {
            phasesOut[i] = _toPhase(_phases[i]);
        }
        return SaleStatus({
            currentPhase: _nextOpenPhase(currentPhase),
            phases: phasesOut,
            totalSold: totalSold,
            startingTime: startingTime,
            endingTime: endingTime,
            paused: paused(),
            funded: _isFunded(),
            claimStart: _effectiveClaimStart(),
            claimStartSet: claimStart != 0
        });
    }

    /// @inheritdoc IPresale
    function userInfo(address user_) external view returns (UserInfo memory) {
        uint256 used = usdContributed[user_];
        Position memory pos = _positions[user_];
        return UserInfo({
            purchased: pos.purchased,
            usdContributed: used,
            // no underflow: `_checkWalletLimits` prevents `usdContributed` from exceeding `maxPerWalletUsd`
            remainingUsd: maxPerWalletUsd - used,
            claimed: pos.claimed,
            claimable: _claimable(user_, _effectiveClaimStart())
        });
    }

    /// @dev Quote: allocation shared with the purchase plus the first blocker from the sale state.
    function _quote(uint256 usdValue_) internal view returns (Quote memory q) {
        q = _previewAllocation(usdValue_);
        QuoteStatus blocker = _saleBlocker();
        if (blocker != QuoteStatus.Ok) q.status = blocker;
    }

    /// @dev First blocker from the sale state, in the order of the purchase checks.
    function _saleBlocker() internal view returns (QuoteStatus) {
        if (paused()) return QuoteStatus.Paused;
        if (block.timestamp < startingTime) return QuoteStatus.NotStarted;
        if (block.timestamp > endingTime) return QuoteStatus.Ended;
        if (!_isFunded()) return QuoteStatus.NotFunded;
        return QuoteStatus.Ok;
    }
}
