// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IPresale, PRESALE_PHASES_COUNT} from "../interfaces/IPresale.sol";
import {PresaleMath} from "../libraries/PresaleMath.sol";
import {PresaleConfig} from "./PresaleConfig.sol";

/// @title PresalePhases
/// @notice Presale phases: validation, allocation of a purchase across phases and phase advancement.
///         Owns `phases`, `totalSold` and `currentPhase`.
abstract contract PresalePhases is PresaleConfig {
    /// @inheritdoc IPresale
    uint256 public constant PHASES_COUNT = PRESALE_PHASES_COUNT;

    /// @dev Phase packed into 1 slot (`docs/DESIGN_DECISIONS.md`). Ranges are validated in the constructor.
    struct PhaseData {
        uint96 cap;
        uint96 sold;
        uint32 price;
        uint32 endTime;
    }

    /// @dev Maximum of each `PhaseData` field; the constructor reverts above it.
    uint256 internal constant MAX_PHASE_CAP = type(uint96).max;
    uint256 internal constant MAX_PHASE_PRICE = type(uint32).max;
    uint256 internal constant MAX_PHASE_END_TIME = type(uint32).max;

    PhaseData[PRESALE_PHASES_COUNT] internal _phases;

    /// @inheritdoc IPresale
    uint256 public totalSold;

    /// @inheritdoc IPresale
    uint256 public currentPhase;

    /// @dev Validates and stores the phases: non-zero caps and prices, ordered deadlines within the
    ///      window and caps that add up to `maxSellingAmount_`.
    /// @param phases_ Cap, price and deadline of each phase (`sold` is ignored).
    /// @param startingTime_ Presale start.
    /// @param endingTime_ Presale end.
    /// @param maxSellingAmount_ Total for sale; must equal the sum of the caps.
    constructor(
        Phase[PRESALE_PHASES_COUNT] memory phases_,
        uint256 startingTime_,
        uint256 endingTime_,
        uint256 maxSellingAmount_
    ) {
        uint256 capSum;
        uint256 prevEnd = startingTime_;
        for (uint256 i; i < PRESALE_PHASES_COUNT; i++) {
            Phase memory ph = phases_[i];
            if (ph.cap == 0) revert ZeroCap(i);
            if (ph.cap > MAX_PHASE_CAP) revert PhaseCapTooLarge(i, ph.cap, MAX_PHASE_CAP);
            if (ph.price == 0) revert ZeroPrice(i);
            if (ph.price > MAX_PHASE_PRICE) revert PhasePriceTooLarge(i, ph.price, MAX_PHASE_PRICE);
            if (ph.endTime <= prevEnd) revert PhasesNotOrdered(i);
            if (ph.endTime > MAX_PHASE_END_TIME) revert PhaseEndTimeTooLarge(i, ph.endTime, MAX_PHASE_END_TIME);
            prevEnd = ph.endTime;
            capSum += ph.cap;
            // safe casts: each field was checked against its type's maximum in the lines above
            _phases[i] = PhaseData(uint96(ph.cap), 0, uint32(ph.price), uint32(ph.endTime));
        }
        if (prevEnd > endingTime_) revert PhaseEndsAfterSale();
        if (capSum != maxSellingAmount_) revert CapsMismatch(capSum, maxSellingAmount_);
    }

    /// @inheritdoc IPresale
    function getPhase(uint256 phase_) external view returns (Phase memory) {
        if (phase_ >= PRESALE_PHASES_COUNT) revert InvalidPhase(phase_);
        return _toPhase(_phases[phase_]);
    }

    /// @inheritdoc IPresale
    function phases(uint256 index) external view returns (uint256 cap, uint256 price, uint256 endTime, uint256 sold) {
        PhaseData memory p = _phases[index];
        return (p.cap, p.price, p.endTime, p.sold);
    }

    /// @dev Writes to storage an allocation already computed by `_previewAllocation`: `sold` of each phase with
    ///      tokens, `totalSold` and `currentPhase` (with `PhaseChanged` if it advances).
    function _applyAllocation(Quote memory q_) internal {
        for (uint256 i; i < PRESALE_PHASES_COUNT; i++) {
            uint256 amount = q_.tokensPerPhase[i];
            if (amount != 0) _phases[i].sold = SafeCast.toUint96(_phases[i].sold + amount);
        }
        totalSold += q_.tokens;

        if (q_.finalPhase != currentPhase) {
            currentPhase = q_.finalPhase;
            emit PhaseChanged(q_.finalPhase);
        }
    }

    /// @dev First phase, starting at `from_`, that is neither full nor expired; `PHASES_COUNT` if there is none.
    function _nextOpenPhase(uint256 from_) internal view returns (uint256 idx) {
        idx = from_;
        while (
            idx < PRESALE_PHASES_COUNT
                && (_phases[idx].sold >= _phases[idx].cap || block.timestamp >= _phases[idx].endTime)
        ) {
            idx++;
        }
    }

    /// @dev Computes, without writing storage, how a USD value (18 decimals) would be allocated across phases,
    ///      advancing when a phase fills up or expires and splitting the purchase if it crosses a boundary.
    ///      `status` is `Ok`, `SoldOut` (not enough cap for the whole amount) or `AmountTooSmall` (zero tokens);
    ///      in those last two cases tokens, breakdown and final phase are zero.
    function _previewAllocation(uint256 usdValue_) internal view returns (Quote memory q) {
        q.usdValue = usdValue_;
        uint256 remaining = usdValue_;
        uint256 phaseIdx = currentPhase;
        uint256 totalTokens;

        while (remaining > 0) {
            phaseIdx = _nextOpenPhase(phaseIdx);
            if (phaseIdx >= PRESALE_PHASES_COUNT) {
                q.status = QuoteStatus.SoldOut;
                delete q.tokensPerPhase;
                return q;
            }

            PhaseData storage p = _phases[phaseIdx];
            uint256 tokens;
            (tokens, remaining) = PresaleMath.fillPhase(remaining, p.cap - p.sold, p.price);
            q.tokensPerPhase[phaseIdx] = tokens;
            totalTokens += tokens;
            // the phase is now full: if some amount remains, continue with the next one
            if (remaining > 0) phaseIdx++;
        }

        if (totalTokens == 0) {
            q.status = QuoteStatus.AmountTooSmall;
            return q;
        }
        // Defense in depth inherited from the prototype: unreachable as long as every phase satisfies
        // `sold <= cap` and the caps add up to `maxSellingAmount` (required by the constructor).
        if (totalSold + totalTokens > maxSellingAmount) {
            q.status = QuoteStatus.SoldOut;
            delete q.tokensPerPhase;
            return q;
        }

        q.tokens = totalTokens;
        q.finalPhase = phaseIdx;
    }

    /// @dev Copies a phase from storage into the ABI struct (all `uint256`).
    function _toPhase(PhaseData memory p_) internal pure returns (Phase memory) {
        return Phase(p_.cap, p_.price, p_.endTime, p_.sold);
    }
}
