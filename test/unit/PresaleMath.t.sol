// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, stdError} from "forge-std/Test.sol";
import {PresaleMath} from "src/libraries/PresaleMath.sol";

/// @notice External harness: the library is `internal`, and `vm.expectRevert` requires an external call.
contract PresaleMathHarness {
    function usdToTokens(uint256 usd18, uint256 price6) external pure returns (uint256) {
        return PresaleMath.usdToTokens(usd18, price6);
    }

    function tokensToUsdCeil(uint256 tokens, uint256 price6) external pure returns (uint256) {
        return PresaleMath.tokensToUsdCeil(tokens, price6);
    }

    function fillPhase(uint256 remaining, uint256 available, uint256 price6) external pure returns (uint256, uint256) {
        return PresaleMath.fillPhase(remaining, available, price6);
    }

    function stableToUsd18(uint256 amount, uint8 decimals) external pure returns (uint256) {
        return PresaleMath.stableToUsd18(amount, decimals);
    }

    function etherToUsd18(uint256 weiAmount, uint256 ethPrice18) external pure returns (uint256) {
        return PresaleMath.etherToUsd18(weiAmount, ethPrice18);
    }

    function feedPriceTo18(uint256 price8) external pure returns (uint256) {
        return PresaleMath.feedPriceTo18(price8);
    }
}

/// @notice `PresaleMath` tests with hand-calculated values.
/// @dev Scenario B phase prices (docs/TOKENOMICS.md, section 4): 10_000, 15_000 and 20_000 (6-decimal USD per token).
contract PresaleMathTest is Test {
    uint256 internal constant P1 = 10_000; // USD 0.010
    uint256 internal constant P2 = 15_000; // USD 0.015
    uint256 internal constant P3 = 20_000; // USD 0.020

    PresaleMathHarness internal h;

    function setUp() public {
        h = new PresaleMathHarness();
    }

    // ---------------------------------------------------------------- usdToTokens

    function test_UsdToTokens_ExactPerPhase() public view {
        // USD 100 / 0.010 = 10,000 tokens
        assertEq(h.usdToTokens(100e18, P1), 10_000e18);
        // USD 150 / 0.015 = 10,000 tokens
        assertEq(h.usdToTokens(150e18, P2), 10_000e18);
        // USD 100 / 0.020 = 5,000 tokens
        assertEq(h.usdToTokens(100e18, P3), 5_000e18);
    }

    function test_UsdToTokens_RoundsDown() public view {
        // 1 wei USD at 0.015: 1e6 / 15,000 = 66.67 -> 66
        assertEq(h.usdToTokens(1, P2), 66);
        // 10 wei USD at 0.015: 1e7 / 15,000 = 666.67 -> 666
        assertEq(h.usdToTokens(10, P2), 666);
        // USD 1 at 0.015: 66.666... tokens -> 66_666_666_666_666_666_666 wei (never ...667)
        assertEq(h.usdToTokens(1e18, P2), 66_666_666_666_666_666_666);
    }

    function test_UsdToTokens_ZeroAndDust() public view {
        assertEq(h.usdToTokens(0, P1), 0);
        // price of 2 USD per token and 1 wei USD: 0.5 wei -> 0
        assertEq(h.usdToTokens(1, 2e6), 0);
        // price of 1 USD per token is the identity
        assertEq(h.usdToTokens(7e18, 1e6), 7e18);
    }

    function test_UsdToTokens_HighPrice() public view {
        // USD 1 at a price of 1,000,000 USD per token: 1e-6 tokens = 1e12 wei
        assertEq(h.usdToTokens(1e18, 1_000_000e6), 1e12);
    }

    function test_UsdToTokens_MaxInputWithoutOverflow() public view {
        uint256 maxUsd = type(uint256).max / 1e6;
        assertEq(h.usdToTokens(maxUsd, 1e6), maxUsd);
    }

    function test_RevertWhen_UsdToTokensOverflows() public {
        uint256 tooBig = type(uint256).max / 1e6 + 1;
        vm.expectRevert(stdError.arithmeticError);
        h.usdToTokens(tooBig, P1);
    }

    function test_RevertWhen_UsdToTokensZeroPrice() public {
        vm.expectRevert(stdError.divisionError);
        h.usdToTokens(1e18, 0);
    }

    // ------------------------------------------------------------ tokensToUsdCeil

    function test_TokensToUsdCeil_Exact() public view {
        // 10,000 tokens at 0.010 = exactly USD 100
        assertEq(h.tokensToUsdCeil(10_000e18, P1), 100e18);
        // 1e6 wei at 0.015 = exactly 15,000 wei USD (no remainder)
        assertEq(h.tokensToUsdCeil(1e6, P2), 15_000);
        // 10,000 tokens at 0.020 = USD 200
        assertEq(h.tokensToUsdCeil(10_000e18, P3), 200e18);
    }

    function test_TokensToUsdCeil_RoundsUpWithRemainder() public view {
        // 1 token wei at 0.015 = 0.015 wei USD -> 1
        assertEq(h.tokensToUsdCeil(1, P2), 1);
        // 66 wei at 0.015 = 0.99 -> 1
        assertEq(h.tokensToUsdCeil(66, P2), 1);
        // 67 wei at 0.015 = 1.005 -> 2
        assertEq(h.tokensToUsdCeil(67, P2), 2);
        // 1e6 + 1 wei at 0.015 = 15,000.015 -> 15,001
        assertEq(h.tokensToUsdCeil(1e6 + 1, P2), 15_001);
    }

    function test_TokensToUsdCeil_Zero() public view {
        assertEq(h.tokensToUsdCeil(0, P1), 0);
        assertEq(h.tokensToUsdCeil(1e18, 0), 0);
    }

    function test_TokensToUsdCeil_HighPrice() public view {
        // 1 token at 1,000,000 USD
        assertEq(h.tokensToUsdCeil(1e18, 1_000_000e6), 1_000_000e18);
    }

    function test_RevertWhen_TokensToUsdCeilProductOverflows() public {
        vm.expectRevert(stdError.arithmeticError);
        h.tokensToUsdCeil(type(uint256).max / P1 + 1, P1);
    }

    /// @dev Surprising behavior: the rounding addition overflows even when `tokens * price` still fits.
    function test_RevertWhen_TokensToUsdCeilRoundingAdditionOverflows() public {
        // product = max (fits), but product + 1e6 overflows
        vm.expectRevert(stdError.arithmeticError);
        h.tokensToUsdCeil(type(uint256).max, 1);
    }

    function test_TokensToUsdCeil_LargestWorkingProduct() public {
        // the expression is `(product + 1e6) - 1`: the real limit is product <= max - 1e6 (not max - 999,999)
        uint256 maxProduct = type(uint256).max - 1e6;
        assertEq(h.tokensToUsdCeil(maxProduct, 1), maxProduct / 1e6 + 1);
        vm.expectRevert(stdError.arithmeticError);
        h.tokensToUsdCeil(maxProduct + 1, 1);
    }

    // ------------------------------------------------------------------ fillPhase

    function test_FillPhase_BelowCap() public view {
        // USD 100 at 0.010 = 10,000 tokens; the phase has 20,000 free
        (uint256 tokens, uint256 rest) = h.fillPhase(100e18, 20_000e18, P1);
        assertEq(tokens, 10_000e18);
        assertEq(rest, 0);
    }

    function test_FillPhase_ExactlyAtCap() public view {
        (uint256 tokens, uint256 rest) = h.fillPhase(100e18, 10_000e18, P1);
        assertEq(tokens, 10_000e18);
        assertEq(rest, 0);
    }

    function test_FillPhase_OneWeiBelowAndAboveCap() public view {
        // cap = desired - 1: crosses, allocates the cap and leaves a remainder
        (uint256 tokens, uint256 rest) = h.fillPhase(100e18, 10_000e18 - 1, P1);
        assertEq(tokens, 10_000e18 - 1);
        // cost = ceil((1e22 - 1) * 1e4 / 1e6) = ceil(1e20 - 0.01) = 1e20; no remainder
        assertEq(rest, 0);

        // cap = desired + 1: does not cross
        (tokens, rest) = h.fillPhase(100e18, 10_000e18 + 1, P1);
        assertEq(tokens, 10_000e18);
        assertEq(rest, 0);
    }

    function test_FillPhase_AboveCapLeavesRemainder() public view {
        // USD 100 at 0.010 but only 4,000 tokens left: they cost USD 40, USD 60 remain
        (uint256 tokens, uint256 rest) = h.fillPhase(100e18, 4_000e18, P1);
        assertEq(tokens, 4_000e18);
        assertEq(rest, 60e18);
    }

    function test_FillPhase_AboveCapCostRoundsUp() public view {
        // USD 1 at 0.015 with 10 wei free: cost = ceil(0.15) = 1 wei USD
        (uint256 tokens, uint256 rest) = h.fillPhase(1e18, 10, P2);
        assertEq(tokens, 10);
        assertEq(rest, 1e18 - 1);
    }

    function test_FillPhase_NoCapacity() public view {
        (uint256 tokens, uint256 rest) = h.fillPhase(100e18, 0, P1);
        assertEq(tokens, 0);
        assertEq(rest, 100e18);
    }

    function test_FillPhase_ZeroRemaining() public view {
        (uint256 tokens, uint256 rest) = h.fillPhase(0, 5_000e18, P1);
        assertEq(tokens, 0);
        assertEq(rest, 0);
        (tokens, rest) = h.fillPhase(0, 0, P1);
        assertEq(tokens, 0);
        assertEq(rest, 0);
    }

    function test_FillPhase_DustBelowOneWeiTokenIsDiscarded() public view {
        // 1 wei USD at 2 USD/token wanted 0 tokens: it is "consumed" without giving anything (remainder 0)
        (uint256 tokens, uint256 rest) = h.fillPhase(1, 1_000e18, 2e6);
        assertEq(tokens, 0);
        assertEq(rest, 0);
    }

    function test_FillPhase_CrossesThreePhasesCumulative() public view {
        // USD 450,000 buy all three full phases (scenario B): 10M * (0.010 + 0.015 + 0.020)
        uint256 cap = 10_000_000e18;
        uint256 remaining = 450_000e18;
        uint256 total;
        uint256[3] memory prices = [P1, P2, P3];
        for (uint256 i = 0; i < 3; i++) {
            (uint256 t, uint256 r) = h.fillPhase(remaining, cap, prices[i]);
            total += t;
            remaining = r;
            assertEq(t, cap);
        }
        assertEq(total, 30_000_000e18);
        assertEq(remaining, 0);
    }

    function test_RevertWhen_FillPhaseZeroPrice() public {
        vm.expectRevert(stdError.divisionError);
        h.fillPhase(1e18, 1e18, 0);
    }

    // -------------------------------------------------------------- stableToUsd18

    function test_StableToUsd18_SixDecimals() public view {
        assertEq(h.stableToUsd18(100e6, 6), 100e18);
        assertEq(h.stableToUsd18(1, 6), 1e12);
        assertEq(h.stableToUsd18(10e6, 6), 10e18); // minimum purchase
    }

    function test_StableToUsd18_EighteenDecimalsIsIdentity() public view {
        assertEq(h.stableToUsd18(123_456_789e9, 18), 123_456_789e9);
        assertEq(h.stableToUsd18(1, 18), 1);
    }

    function test_StableToUsd18_OtherDecimals() public view {
        assertEq(h.stableToUsd18(7, 0), 7e18);
        assertEq(h.stableToUsd18(5e8, 8), 5e18);
        assertEq(h.stableToUsd18(3e2, 2), 3e18);
    }

    function test_StableToUsd18_Zero() public view {
        assertEq(h.stableToUsd18(0, 6), 0);
        assertEq(h.stableToUsd18(0, 18), 0);
    }

    function test_RevertWhen_StableToUsd18Overflows() public {
        vm.expectRevert(stdError.arithmeticError);
        h.stableToUsd18(type(uint256).max / 1e12 + 1, 6);
    }

    /// @dev The library does not check the `decimals <= 18` precondition (`PresalePricing` does): it underflows.
    function test_RevertWhen_StableToUsd18DecimalsAbove18() public {
        vm.expectRevert(stdError.arithmeticError);
        h.stableToUsd18(1, 19);
    }

    // --------------------------------------------------------------- etherToUsd18

    function test_EtherToUsd18_Exact() public view {
        // 1 ETH at USD 2000 = USD 2000; 0.5 ETH = USD 1000
        assertEq(h.etherToUsd18(1 ether, 2000e18), 2000e18);
        assertEq(h.etherToUsd18(0.5 ether, 2000e18), 1000e18);
        assertEq(h.etherToUsd18(0.005 ether, 2000e18), 10e18);
    }

    function test_EtherToUsd18_RoundsDown() public view {
        // 1 wei at USD 2000 = exactly 2000 wei USD
        assertEq(h.etherToUsd18(1, 2000e18), 2000);
        // 1 wei at USD 0.5 = 0.5 -> 0
        assertEq(h.etherToUsd18(1, 0.5e18), 0);
        // 3 wei at USD 0.5 = 1.5 -> 1
        assertEq(h.etherToUsd18(3, 0.5e18), 1);
    }

    function test_EtherToUsd18_Zero() public view {
        assertEq(h.etherToUsd18(0, 2000e18), 0);
        assertEq(h.etherToUsd18(1 ether, 0), 0);
    }

    function test_RevertWhen_EtherToUsd18Overflows() public {
        vm.expectRevert(stdError.arithmeticError);
        h.etherToUsd18(type(uint256).max / 2000e18 + 1, 2000e18);
    }

    // --------------------------------------------------------------- feedPriceTo18

    function test_FeedPriceTo18() public view {
        assertEq(h.feedPriceTo18(2000e8), 2000e18);
        assertEq(h.feedPriceTo18(1), 1e10);
        assertEq(h.feedPriceTo18(0), 0);
        // 2,345.67891234 USD
        assertEq(h.feedPriceTo18(234_567_891_234), 2_345_678_912_340_000_000_000);
    }

    function test_RevertWhen_FeedPriceTo18Overflows() public {
        vm.expectRevert(stdError.arithmeticError);
        h.feedPriceTo18(type(uint256).max / 1e10 + 1);
    }

    // ----------------------------------------------------------------- composition

    function test_Composition_EthPurchaseInPhase1() public view {
        // 1 ETH at USD 2000 in phase 1 (0.010): 200,000 tokens
        uint256 usd18 = h.etherToUsd18(1 ether, h.feedPriceTo18(2000e8));
        assertEq(usd18, 2000e18);
        assertEq(h.usdToTokens(usd18, P1), 200_000e18);
    }
}
