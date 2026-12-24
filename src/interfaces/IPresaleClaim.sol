// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IPresaleClaim
/// @notice Surface of the buyers' vested claim: 20% at the TGE and the rest linearly over 90 days
///         (`docs/DESIGN_DECISIONS.md`). The TGE (`claimStart`) is set by the owner only once, between the end
///         of the sale and 30 days later; if not set, it is automatic at `endingTime + 30 days`.
/// @dev The errors (`ClaimNotStarted`, `NothingToClaim`, `ClaimStartAlreadySet`, `ClaimStartTooEarly`,
///      `ClaimStartTooLate`) are in `IPresaleErrors`.
interface IPresaleClaim {
    /// @notice Emitted when a user claims tokens.
    /// @param user User.
    /// @param amount Tokens delivered in this claim.
    event TokensClaimed(address indexed user, uint256 amount);

    /// @notice Emitted when the owner sets the TGE date.
    /// @param claimStart TGE timestamp.
    event ClaimStartSet(uint256 claimStart);

    /// @notice Claims the tokens vested so far (`claimable`). Reverts with `ClaimNotStarted` before the
    ///         effective TGE and with `NothingToClaim` if nothing is available. Neither the pause nor the
    ///         blacklist blocks it.
    function claim() external;

    /// @notice Sets the TGE date. Owner only, and only once. It must hold that
    ///         `max(endingTime, now) <= ts_ <= endingTime + MAX_CLAIM_START_DELAY`.
    /// @param ts_ TGE timestamp.
    function setClaimStart(uint256 ts_) external;

    /// @notice Tokens `user_` can claim now (vested minus already claimed). Zero before the TGE.
    /// @param user_ User to query.
    /// @return Claimable tokens (18 decimals).
    function claimable(address user_) external view returns (uint256);

    /// @notice Raw TGE date set by the owner: `0` if not set (the automatic one then applies).
    function claimStart() external view returns (uint256);

    /// @notice Tokens bought per user. Only grows: it does not decrease on claim.
    /// @param user Address to query.
    function purchased(address user) external view returns (uint256);

    /// @notice Tokens already delivered per user.
    /// @param user Address to query.
    function claimed(address user) external view returns (uint256);

    /// @notice Total tokens claimed by all users.
    function totalClaimed() external view returns (uint256);

    /// @notice Portion released at the TGE, in basis points (2_000 = 20%).
    function TGE_BPS() external view returns (uint256);

    /// @notice Duration of the linear release after the TGE.
    function VESTING_DURATION() external view returns (uint256);

    /// @notice Maximum delay of the TGE relative to `endingTime`.
    function MAX_CLAIM_START_DELAY() external view returns (uint256);
}
