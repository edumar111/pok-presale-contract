// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {SafeERC20, IERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IPresaleClaim} from "../interfaces/IPresaleClaim.sol";
import {VestingMath} from "../libraries/VestingMath.sol";
import {PresaleConfig} from "./PresaleConfig.sol";

/// @title PresaleClaim
/// @notice Tokens owed to buyers and their vested delivery (20% at the TGE, the rest linearly over
///         90 days). Owns `purchased`, `claimed`, `totalClaimed` and `claimStart`.
abstract contract PresaleClaim is PresaleConfig, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @inheritdoc IPresaleClaim
    uint256 public constant TGE_BPS = 2_000;

    /// @inheritdoc IPresaleClaim
    uint256 public constant VESTING_DURATION = 90 days;

    /// @inheritdoc IPresaleClaim
    uint256 public constant MAX_CLAIM_START_DELAY = 30 days;

    /// @dev A buyer's position in one slot. `purchased` is cumulative, always <= `totalSold`
    ///      (< 2^98); `claimed` <= `purchased`. Writes use `SafeCast`.
    struct Position {
        uint128 purchased;
        uint128 claimed;
    }

    mapping(address => Position) internal _positions;

    /// @inheritdoc IPresaleClaim
    uint256 public totalClaimed;

    /// @inheritdoc IPresaleClaim
    uint256 public claimStart;

    /// @inheritdoc IPresaleClaim
    function claim() external nonReentrant {
        uint256 start = _effectiveClaimStart();
        if (block.timestamp < start) revert ClaimNotStarted(start);

        uint256 amount = _claimable(msg.sender, start);
        if (amount == 0) revert NothingToClaim();

        Position storage pos = _positions[msg.sender];
        pos.claimed = SafeCast.toUint128(pos.claimed + amount);
        totalClaimed += amount;

        emit TokensClaimed(msg.sender, amount);
        IERC20(saleTokenAddress).safeTransfer(msg.sender, amount);
    }

    /// @inheritdoc IPresaleClaim
    function purchased(address user) external view returns (uint256) {
        return _positions[user].purchased;
    }

    /// @inheritdoc IPresaleClaim
    function claimed(address user) external view returns (uint256) {
        return _positions[user].claimed;
    }

    /// @inheritdoc IPresaleClaim
    function claimable(address user_) external view returns (uint256) {
        return _claimable(user_, _effectiveClaimStart());
    }

    /// @dev Adds bought tokens to a user's total.
    function _creditTokens(address user_, uint256 tokens_) internal {
        Position storage pos = _positions[user_];
        pos.purchased = SafeCast.toUint128(pos.purchased + tokens_);
    }

    /// @dev Sets the TGE only once, within `[max(endingTime, now), endingTime + MAX_CLAIM_START_DELAY]`.
    function _setClaimStart(uint256 ts_) internal {
        if (claimStart != 0) revert ClaimStartAlreadySet(claimStart);

        uint256 earliest = endingTime > block.timestamp ? endingTime : block.timestamp;
        if (ts_ < earliest) revert ClaimStartTooEarly(ts_, earliest);

        uint256 latest = endingTime + MAX_CLAIM_START_DELAY;
        if (ts_ > latest) revert ClaimStartTooLate(ts_, latest);

        claimStart = ts_;
        emit ClaimStartSet(ts_);
    }

    /// @dev Effective TGE: the one set by the owner or, if none was set, `endingTime + MAX_CLAIM_START_DELAY`.
    function _effectiveClaimStart() internal view returns (uint256) {
        uint256 cs = claimStart;
        return cs == 0 ? endingTime + MAX_CLAIM_START_DELAY : cs;
    }

    /// @dev Vested so far minus what was already claimed. No underflow: `claimed` is always an earlier `vested`
    ///      value and `vested` is monotonic in time and in the total.
    function _claimable(address user_, uint256 start_) internal view returns (uint256) {
        if (block.timestamp < start_) return 0;
        Position memory pos = _positions[user_];
        return VestingMath.vested(pos.purchased, TGE_BPS, block.timestamp - start_, VESTING_DURATION) - pos.claimed;
    }
}
