// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {VestingMath} from "src/libraries/VestingMath.sol";

/// @notice Symbolic tests of `VestingMath.vested` with halmos (`docs/audit/manual-review.md`).
///         They use the real `PresaleClaim` parameters (`TGE_BPS = 2_000`, `VESTING_DURATION = 90 days`) and the
///         total bounded by the sale cap (30,000,000 POK, `docs/TOKENOMICS.md`).
/// @dev `forge test` does not run the `check_*` functions (they do not start with `test`): only halmos does.
///      Command: `halmos --contract VestingMathHalmosTest` (see `docs/audit/manual-review.md`, section 5).
///      `vested <= total` and monotonicity in time and total were also attempted, but the solver does not finish
///      within 120 s (product of two symbolic values); `VestingMath.fuzz.t.sol` still covers them.
contract VestingMathHalmosTest is Test {
    uint256 internal constant TGE_BPS = 2_000;
    uint256 internal constant DURATION = 90 days;
    uint256 internal constant MAX_TOTAL = 30_000_000 ether;
    /// @dev Bound for the times: ten years, well above the vesting.
    uint256 internal constant MAX_ELAPSED = 3650 days;

    /// @dev From the end of the duration the exact total is vested.
    function check_fullAtOrAfterEnd(uint256 total, uint256 elapsed) public pure {
        vm.assume(total <= MAX_TOTAL && elapsed >= DURATION && elapsed <= MAX_ELAPSED);
        assert(VestingMath.vested(total, TGE_BPS, elapsed, DURATION) == total);
    }

    /// @dev At the exact TGE 20% rounded down is vested.
    function check_atTgeIsRoundedDownShare(uint256 total) public pure {
        vm.assume(total <= MAX_TOTAL);
        assert(VestingMath.vested(total, TGE_BPS, 0, DURATION) == total * TGE_BPS / VestingMath.BPS);
    }
}
