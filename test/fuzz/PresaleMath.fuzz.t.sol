// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {PresaleMath} from "src/libraries/PresaleMath.sol";

/// @notice Properties of `PresaleMath` with random inputs.
contract PresaleMathFuzzTest is Test {
    uint256 internal constant MAX_PRICE = 1_000_000e6; // USD 1,000,000 per token
    // generous relative to any real amount; near max/1e6 the rounding in tokensToUsdCeil overflows (see unit test)
    uint256 internal constant MAX_USD = 1e40;
    uint256 internal constant MAX_TOKENS = 1e40; // generous: tokens * MAX_PRICE does not overflow

    /// @dev Round trip: the cost of the tokens received never exceeds the USD paid.
    function testFuzz_RoundTripCostNeverExceedsPaid(uint256 usd18, uint256 price6) public pure {
        usd18 = bound(usd18, 0, MAX_USD);
        price6 = bound(price6, 1, MAX_PRICE);
        uint256 tokens = PresaleMath.usdToTokens(usd18, price6);
        assertLe(PresaleMath.tokensToUsdCeil(tokens, price6), usd18);
    }

    /// @dev Reverse round trip: paying the cost (rounded up) of N tokens gives at least N tokens.
    function testFuzz_CostOfTokensBuysAtLeastThoseTokens(uint256 tokens, uint256 price6) public pure {
        tokens = bound(tokens, 0, MAX_TOKENS);
        price6 = bound(price6, 1, MAX_PRICE);
        uint256 cost = PresaleMath.tokensToUsdCeil(tokens, price6);
        assertGe(PresaleMath.usdToTokens(cost, price6), tokens);
    }

    /// @dev The ceiling cost differs from the exact cost by less than 1 wei USD.
    function testFuzz_CeilIsWithinOneWeiOfExact(uint256 tokens, uint256 price6) public pure {
        tokens = bound(tokens, 0, MAX_TOKENS);
        price6 = bound(price6, 1, MAX_PRICE);
        uint256 cost = PresaleMath.tokensToUsdCeil(tokens, price6);
        uint256 floorCost = tokens * price6 / 1e6;
        assertGe(cost, floorCost);
        assertLe(cost - floorCost, 1);
        if ((tokens * price6) % 1e6 == 0) assertEq(cost, floorCost);
    }

    function testFuzz_UsdToTokensMonotonicInUsd(uint256 a, uint256 b, uint256 price6) public pure {
        a = bound(a, 0, MAX_USD);
        b = bound(b, a, MAX_USD);
        price6 = bound(price6, 1, MAX_PRICE);
        assertLe(PresaleMath.usdToTokens(a, price6), PresaleMath.usdToTokens(b, price6));
    }

    function testFuzz_UsdToTokensDecreasingInPrice(uint256 usd18, uint256 p1, uint256 p2) public pure {
        usd18 = bound(usd18, 0, MAX_USD);
        p1 = bound(p1, 1, MAX_PRICE);
        p2 = bound(p2, p1, MAX_PRICE);
        assertGe(PresaleMath.usdToTokens(usd18, p1), PresaleMath.usdToTokens(usd18, p2));
    }

    function testFuzz_TokensToUsdCeilMonotonicInTokens(uint256 a, uint256 b, uint256 price6) public pure {
        a = bound(a, 0, MAX_TOKENS);
        b = bound(b, a, MAX_TOKENS);
        price6 = bound(price6, 1, MAX_PRICE);
        assertLe(PresaleMath.tokensToUsdCeil(a, price6), PresaleMath.tokensToUsdCeil(b, price6));
    }

    /// @dev `fillPhase` never allocates more than is free nor charges more than offered, and the accounting adds up.
    function testFuzz_FillPhaseNeverOverAllocatesOrOvercharges(uint256 remaining, uint256 available, uint256 price6)
        public
        pure
    {
        remaining = bound(remaining, 0, MAX_USD);
        available = bound(available, 0, MAX_TOKENS);
        price6 = bound(price6, 1, MAX_PRICE);

        (uint256 tokens, uint256 rest) = PresaleMath.fillPhase(remaining, available, price6);

        assertLe(tokens, available, "allocates more than what is free");
        assertLe(rest, remaining, "the remainder grows");
        // the value of what is delivered, rounded up, never exceeds what was offered
        assertLe(PresaleMath.tokensToUsdCeil(tokens, price6), remaining, "charges more than offered");
    }

    /// @dev If there is a remainder, the phase is exhausted; if the phase is not exhausted, there is no remainder.
    function testFuzz_FillPhaseRemainderImpliesPhaseExhausted(uint256 remaining, uint256 available, uint256 price6)
        public
        pure
    {
        remaining = bound(remaining, 0, MAX_USD);
        available = bound(available, 0, MAX_TOKENS);
        price6 = bound(price6, 1, MAX_PRICE);

        (uint256 tokens, uint256 rest) = PresaleMath.fillPhase(remaining, available, price6);
        if (rest > 0) {
            assertEq(tokens, available);
            // the remainder is exactly the USD minus the ceiling cost of the phase
            assertEq(rest, remaining - PresaleMath.tokensToUsdCeil(available, price6));
        }
        if (tokens < available) assertEq(rest, 0);
    }

    /// @dev With spare cap, `fillPhase` matches `usdToTokens`.
    function testFuzz_FillPhaseWithRoomEqualsUsdToTokens(uint256 remaining, uint256 price6) public pure {
        remaining = bound(remaining, 0, MAX_USD);
        price6 = bound(price6, 1, MAX_PRICE);
        uint256 wanted = PresaleMath.usdToTokens(remaining, price6);
        (uint256 tokens, uint256 rest) = PresaleMath.fillPhase(remaining, wanted, price6);
        assertEq(tokens, wanted);
        assertEq(rest, 0);
    }

    /// @dev Chaining the allocation across phases never delivers tokens worth more than offered.
    function testFuzz_FillPhaseChainConservesValue(uint256 usd18, uint256 cap1, uint256 cap2, uint256 cap3)
        public
        pure
    {
        usd18 = bound(usd18, 0, 1_000_000e18);
        uint256[3] memory caps = [bound(cap1, 0, 1e28), bound(cap2, 0, 1e28), bound(cap3, 0, 1e28)];
        uint256[3] memory prices = [uint256(10_000), 15_000, 20_000];

        uint256 remaining = usd18;
        uint256 cost;
        for (uint256 i = 0; i < 3; i++) {
            (uint256 t, uint256 r) = PresaleMath.fillPhase(remaining, caps[i], prices[i]);
            assertLe(t, caps[i]);
            cost += PresaleMath.tokensToUsdCeil(t, prices[i]);
            remaining = r;
        }
        assertLe(cost, usd18);
    }

    function testFuzz_StableToUsd18IsExactAndInvertible(uint256 amount, uint8 decimals) public pure {
        decimals = uint8(bound(decimals, 0, 18));
        amount = bound(amount, 0, type(uint256).max / 10 ** (18 - decimals));
        uint256 usd18 = PresaleMath.stableToUsd18(amount, decimals);
        assertEq(usd18 / 10 ** (18 - decimals), amount);
        assertEq(usd18 % 10 ** (18 - decimals), 0);
    }

    function testFuzz_EtherToUsd18RoundsDownAndIsMonotonic(uint256 w1, uint256 w2, uint256 price18) public pure {
        price18 = bound(price18, 0, 1_000_000e18);
        w1 = bound(w1, 0, 1e30);
        w2 = bound(w2, w1, 1e30);
        uint256 u1 = PresaleMath.etherToUsd18(w1, price18);
        assertLe(u1, PresaleMath.etherToUsd18(w2, price18));
        // floor: u1 * 1e18 <= w1 * price < (u1 + 1) * 1e18
        assertLe(u1 * 1e18, w1 * price18);
        assertGt((u1 + 1) * 1e18, w1 * price18);
    }

    function testFuzz_FeedPriceTo18IsExact(uint256 price8) public pure {
        price8 = bound(price8, 0, type(uint256).max / 1e10);
        uint256 p18 = PresaleMath.feedPriceTo18(price8);
        assertEq(p18 / 1e10, price8);
        assertEq(p18 % 1e10, 0);
    }
}
