// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title VestingMath
/// @notice Pure math of the buyers' vesting: a fixed portion at the TGE and the rest linear.
library VestingMath {
    /// @dev Basis points denominator.
    uint256 internal constant BPS = 10_000;

    /// @notice Tokens vested `elapsed` seconds after the TGE.
    /// @dev Preconditions (guaranteed by the `PresaleClaim` constants): `tgeBps <= BPS`, `duration > 0`.
    ///      Rounds down in both divisions; the TGE remainder (less than 1 wei) is delivered in the linear
    ///      part and the total is exact at the end. No overflow with totals up to 3e25 and
    ///      time spans of years.
    /// @param total Tokens bought.
    /// @param tgeBps Portion released at the TGE, in basis points.
    /// @param elapsed Seconds elapsed since the TGE.
    /// @param duration Duration of the linear release.
    /// @return Vested tokens (<= `total`).
    function vested(uint256 total, uint256 tgeBps, uint256 elapsed, uint256 duration) internal pure returns (uint256) {
        if (elapsed >= duration) return total;
        // both divisions round down, in favor of the protocol
        uint256 atTge = total * tgeBps / BPS;
        return atTge + (total - atTge) * elapsed / duration;
    }
}
