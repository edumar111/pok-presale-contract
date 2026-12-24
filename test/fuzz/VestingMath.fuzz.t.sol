// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {VestingMath} from "src/libraries/VestingMath.sol";

/// @notice Properties of `VestingMath.vested` (I3, I5, I6 in `docs/DESIGN_DECISIONS.md`).
contract VestingMathFuzzTest is Test {
    uint256 internal constant MAX_TOTAL = 30_000_000 ether;
    uint256 internal constant MAX_DURATION = 3650 days;

    function testFuzz_neverExceedsTotal(uint256 total, uint256 tgeBps, uint256 elapsed, uint256 duration) public pure {
        total = bound(total, 0, MAX_TOTAL);
        tgeBps = bound(tgeBps, 0, VestingMath.BPS);
        duration = bound(duration, 1, MAX_DURATION);
        elapsed = bound(elapsed, 0, 2 * MAX_DURATION);
        assertLe(VestingMath.vested(total, tgeBps, elapsed, duration), total);
    }

    /// @dev I5: at the exact TGE `total * tgeBps / BPS` is vested.
    function testFuzz_atTgeIsRoundedDownShare(uint256 total, uint256 tgeBps, uint256 duration) public pure {
        total = bound(total, 0, MAX_TOTAL);
        tgeBps = bound(tgeBps, 0, VestingMath.BPS);
        duration = bound(duration, 1, MAX_DURATION);
        assertEq(VestingMath.vested(total, tgeBps, 0, duration), total * tgeBps / VestingMath.BPS);
    }

    /// @dev I6: when the duration ends the exact total is vested.
    function testFuzz_fullAtEndOfDuration(uint256 total, uint256 tgeBps, uint256 extra, uint256 duration) public pure {
        total = bound(total, 0, MAX_TOTAL);
        tgeBps = bound(tgeBps, 0, VestingMath.BPS);
        duration = bound(duration, 1, MAX_DURATION);
        extra = bound(extra, 0, MAX_DURATION);
        assertEq(VestingMath.vested(total, tgeBps, duration + extra, duration), total);
    }

    /// @dev I3: does not decrease over time.
    function testFuzz_monotonicInElapsed(uint256 total, uint256 tgeBps, uint256 e1, uint256 e2, uint256 duration)
        public
        pure
    {
        total = bound(total, 0, MAX_TOTAL);
        tgeBps = bound(tgeBps, 0, VestingMath.BPS);
        duration = bound(duration, 1, MAX_DURATION);
        e1 = bound(e1, 0, 2 * MAX_DURATION);
        e2 = bound(e2, e1, 2 * MAX_DURATION);
        assertLe(VestingMath.vested(total, tgeBps, e1, duration), VestingMath.vested(total, tgeBps, e2, duration));
    }

    /// @dev I3: does not decrease with the total (a new purchase never reduces the vested amount).
    function testFuzz_monotonicInTotal(uint256 t1, uint256 t2, uint256 tgeBps, uint256 elapsed, uint256 duration)
        public
        pure
    {
        t1 = bound(t1, 0, MAX_TOTAL);
        t2 = bound(t2, t1, MAX_TOTAL);
        tgeBps = bound(tgeBps, 0, VestingMath.BPS);
        duration = bound(duration, 1, MAX_DURATION);
        elapsed = bound(elapsed, 0, 2 * MAX_DURATION);
        assertLe(VestingMath.vested(t1, tgeBps, elapsed, duration), VestingMath.vested(t2, tgeBps, elapsed, duration));
    }

    /// @dev Expected value independent of the implementation: the rational ideal
    ///      `total * (tge * D + (BPS - tge) * e) / (BPS * D)` is compared by cross-multiplication, without repeating
    ///      the integer divisions. The vested amount never exceeds it and stays within 2 wei (two roundings).
    function testFuzz_matchesRationalIdealWithinTwoWei(uint256 total, uint256 tgeBps, uint256 elapsed, uint256 duration)
        public
        pure
    {
        total = bound(total, 0, MAX_TOTAL);
        tgeBps = bound(tgeBps, 0, VestingMath.BPS);
        duration = bound(duration, 1, MAX_DURATION);
        elapsed = bound(elapsed, 0, duration - 1);
        uint256 v = VestingMath.vested(total, tgeBps, elapsed, duration);
        uint256 scaled = total * (tgeBps * duration + (VestingMath.BPS - tgeBps) * elapsed); // ideal * BPS * D
        assertLe(v * VestingMath.BPS * duration, scaled, "vests more than the ideal");
        assertGt((v + 2) * VestingMath.BPS * duration, scaled, "falls 2 wei or more short of the ideal");
    }

    /// @dev With the real parameters (20% and 90 days) and a total that is a multiple of 5 wei, the TGE is exact and at
    ///      `elapsed = 45 days` exactly 60% is vested.
    function testFuzz_realParametersExactMilestones(uint256 units) public pure {
        uint256 total = bound(units, 0, MAX_TOTAL / 5) * 5;
        assertEq(VestingMath.vested(total, 2_000, 0, 90 days), total / 5);
        assertEq(VestingMath.vested(total, 2_000, 45 days, 90 days), total * 3 / 5);
        assertEq(VestingMath.vested(total, 2_000, 90 days, 90 days), total);
    }

    /// @dev Joint I3: with more total and more time, never less is vested (a new purchase in between
    ///      claims cannot leave `claimed > vested`).
    function testFuzz_monotonicInBoth(uint256 t1, uint256 t2, uint256 e1, uint256 e2) public pure {
        t1 = bound(t1, 0, MAX_TOTAL);
        t2 = bound(t2, t1, MAX_TOTAL);
        e1 = bound(e1, 0, 200 days);
        e2 = bound(e2, e1, 200 days);
        assertLe(VestingMath.vested(t1, 2_000, e1, 90 days), VestingMath.vested(t2, 2_000, e2, 90 days));
    }
}
