// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";
import {VestingMath} from "src/libraries/VestingMath.sol";

/// @notice End-to-end fuzz properties of purchase and claim.
/// @dev No per-wallet limits and with small phases (USD 2,000, USD 4,500 and the rest) so that purchases
///      cross phases by cap. Bounded only with `bound()`; cases are never discarded.
contract PresaleBuyClaimFuzzTest is PresaleBase {
    uint256 internal constant P1_CAP = 200_000 ether; // costs USD 2,000
    uint256 internal constant P2_CAP = 300_000 ether; // costs USD 4,500

    address internal carol = makeAddr("carol");
    address internal dave = makeAddr("dave");
    address[4] internal actors;

    function _deployMain() internal override returns (Presale) {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = P1_CAP;
        ph[1].cap = P2_CAP;
        ph[2].cap = MAX - P1_CAP - P2_CAP;
        return _deployNoLimits(address(saleToken), address(usdt), receiver, ph);
    }

    function setUp() public override {
        super.setUp();
        vm.warp(start);
        actors = [alice, bob, carol, dave];
        for (uint256 i; i < 4; i++) {
            usdt.mint(actors[i], 1e15);
            usdc.mint(actors[i], 1e9 ether);
            vm.deal(actors[i], 1e7 ether);
            vm.startPrank(actors[i]);
            usdt.approve(address(presale), type(uint256).max);
            usdc.approve(address(presale), type(uint256).max);
            vm.stopPrank();
        }
    }

    /* --------------------------------- helpers -------------------------------- */

    struct Result {
        uint256 purchased;
        uint256 totalSold;
        uint256 usdContributed;
        uint256 currentPhase;
        uint256[3] soldByPhase;
    }

    function _result(address who) internal view returns (Result memory r) {
        r.purchased = presale.purchased(who);
        r.totalSold = presale.totalSold();
        r.usdContributed = presale.usdContributed(who);
        r.currentPhase = presale.currentPhase();
        for (uint256 i; i < 3; i++) {
            (,,, r.soldByPhase[i]) = presale.phases(i);
        }
    }

    function _assertSameResult(Result memory a, Result memory b) internal pure {
        assertEq(a.purchased, b.purchased, "purchased");
        assertEq(a.totalSold, b.totalSold, "totalSold");
        assertEq(a.usdContributed, b.usdContributed, "usdContributed");
        assertEq(a.currentPhase, b.currentPhase, "currentPhase");
        for (uint256 i; i < 3; i++) {
            assertEq(a.soldByPhase[i], b.soldByPhase[i], "phase sold");
        }
    }

    function _sumSold() internal view returns (uint256 sum) {
        for (uint256 i; i < 3; i++) {
            (uint256 cap,,, uint256 sold) = presale.phases(i);
            assertLe(sold, cap, "phase sold > cap");
            sum += sold;
        }
    }

    function _sumUsers() internal view returns (uint256 sum) {
        for (uint256 i; i < 4; i++) {
            sum += presale.purchased(actors[i]);
        }
    }

    /// @dev Random prior state: bob buys with USDT between 0 and `maxUnits` 6-decimal units.
    function _preload(uint256 seed, uint256 maxUnits) internal {
        uint256 pre = bound(seed, 0, maxUnits);
        if (pre > 0) _buyUsdt(bob, pre);
    }

    /* ------------------- 6 vs 18 decimal stable: same result ------------------- */

    /// @dev Paying the same USD with USDT (6 dec) or with USDC (18 dec), from the same state (phase crossing
    ///      included), leaves `purchased`, `totalSold`, the amount sold per phase and the contribution identical.
    function testFuzz_stable6And18DecimalsGiveSameResult(uint256 preSeed, uint256 unitsSeed, uint256 dt) public {
        vm.warp(start + bound(dt, 0, 2_900));
        _preload(preSeed, 8_000e6);
        // up to USD 20,000: crosses phases 1 and 2 and reaches 3
        uint256 units = bound(unitsSeed, 1, 20_000e6);
        uint256 snap = vm.snapshotState();

        _buyUsdt(alice, units);
        Result memory viaUsdt = _result(alice);

        assertTrue(vm.revertToState(snap));
        vm.prank(alice);
        presale.buyWithStable(address(usdc), units * 1e12, 0);
        Result memory viaUsdc = _result(alice);

        _assertSameResult(viaUsdt, viaUsdc);
        assertEq(viaUsdt.usdContributed, units * 1e12);
    }

    /// @dev A purchase that fills phase 1 and falls into phase 2 allocates the tokens exactly between both, the same
    ///      with USDT (6 decimals) as with USDC (18 decimals), starting from the same state.
    function testFuzz_stableDecimalsCrossingPhaseMatchesPhaseSplit(uint256 extraUnits) public {
        uint256 phase1Units = P1_CAP * PRICE_1 / 1e6 / 1e12; // USD it costs to fill phase 1, in 6-dec units
        // the extra (>= USD 15) falls into phase 2 and buys at least 1,000 tokens at USD 0.015
        uint256 extra = bound(extraUnits, 15e6, 1_000e6);
        uint256 units = phase1Units + extra;
        uint256 expected2 = (extra * 1e12) * 1e6 / PRICE_2;
        uint256 snap = vm.snapshotState();

        _buyUsdt(alice, units);
        _assertSplit(expected2);
        Result memory viaUsdt = _result(alice);

        assertTrue(vm.revertToState(snap));
        vm.prank(alice);
        presale.buyWithStable(address(usdc), units * 1e12, 0);
        _assertSplit(expected2);
        _assertSameResult(viaUsdt, _result(alice));
    }

    function _assertSplit(uint256 expected2) internal view {
        (,,, uint256 s1) = presale.phases(0);
        (,,, uint256 s2) = presale.phases(1);
        assertEq(s1, P1_CAP);
        assertEq(s2, expected2);
        assertEq(presale.purchased(alice), s1 + s2);
        assertEq(presale.currentPhase(), 1);
    }

    /* ------------------------------ ETH at random oracle prices ------------------------------ */

    /// @dev With any valid feed price, the tokens received are `floor(usd * 1e6 / price)` with
    ///      `usd = floor(wei * price18 / 1e18)`, and they are credited to the buyer and the phase.
    function testFuzz_etherPurchaseMatchesOraclePrice(uint256 priceSeed, uint256 usdSeed) public {
        uint256 p8 = bound(priceSeed, 1e6, 1e12); // USD 0.01 to USD 10,000 per ETH
        feed.set(int256(p8), vm.getBlockTimestamp());
        uint256 p18 = p8 * 1e10;
        uint256 targetUsd = bound(usdSeed, 1e18, 1_900e18); // fits in phase 1
        uint256 value = (targetUsd * 1e18 + p18 - 1) / p18;
        uint256 usd = value * p18 / 1e18;
        uint256 expected = usd * 1e6 / PRICE_1;
        assertGt(expected, 0);

        uint256 receiverBefore = receiver.balance;
        vm.prank(alice);
        presale.buyWithEther{value: value}(expected);

        assertEq(presale.purchased(alice), expected);
        assertEq(presale.totalSold(), expected);
        (,,, uint256 s1) = presale.phases(0);
        assertEq(s1, expected);
        assertEq(presale.usdContributed(alice), usd);
        assertEq(receiver.balance - receiverBefore, value);
        assertEq(address(presale).balance, 0);
    }

    /// @dev With `wei` a multiple of 1e8 the USD conversion is exact: paying in ETH gives the same as paying that USD
    ///      in USDC, taking both purchases from the same state.
    function testFuzz_etherEqualsStableForSameUsdWhenConversionExact(uint256 priceSeed, uint256 kSeed, uint256 preSeed)
        public
    {
        uint256 p8 = bound(priceSeed, 1e6, 1e12);
        feed.set(int256(p8), vm.getBlockTimestamp());
        _preload(preSeed, 1_500e6);
        // usd18 = (wei / 1e8) * p8 exact
        uint256 kMin = 1e18 / p8 + 1;
        uint256 kMax = 1_900e18 / p8; // USD stays <= 1,900 (plus the preload it fits in phase 1 or crosses it)
        uint256 k = bound(kSeed, kMin, kMax > kMin ? kMax : kMin);
        uint256 value = k * 1e8;
        uint256 usd = k * p8;
        uint256 snap = vm.snapshotState();

        vm.prank(alice);
        presale.buyWithEther{value: value}(0);
        Result memory viaEth = _result(alice);

        assertTrue(vm.revertToState(snap));
        vm.prank(alice);
        presale.buyWithStable(address(usdc), usd, 0);
        Result memory viaUsdc = _result(alice);

        _assertSameResult(viaEth, viaUsdc);
        assertEq(viaEth.usdContributed, usd);
    }

    /* ----------------------- purchase sequences: caps and conservation ----------------------- */

    /// @dev Purchases by several actors with USDT, USDC and ETH (changing oracle price) and time jumps.
    ///      After each step: `totalSold <= max`, each phase `<=` its cap, `sum(phases) == sum(users) == totalSold`,
    ///      the phase never goes back, and a failed purchase changes nothing.
    function testFuzz_purchaseSequencesRespectCapsAndConserve(uint256[14] memory seeds, uint256 n) public {
        n = bound(n, 1, 14);
        uint256 lastPhase;
        for (uint256 i; i < n; i++) {
            uint256 h = seeds[i];
            address who = actors[h % 4];
            uint256 kind = (h >> 8) % 3; // 0 usdt, 1 usdc, 2 eth
            vm.warp(vm.getBlockTimestamp() + (h >> 16) % 180); // 14 * 179 < 3,000: almost always within the sale
            uint256 p8 = bound(h >> 128, 1e8, 1e11);
            feed.set(int256(p8), vm.getBlockTimestamp());

            uint256 units = bound(h >> 64, 1, 10 ** (6 + (h >> 40) % 6)); // 1 unit to USD 100,000
            uint256 soldBefore = presale.totalSold();
            uint256 userBefore = presale.purchased(who);
            uint256 usdBefore = presale.usdContributed(who);
            uint256 usd18 = units * 1e12;

            bool ok = true;
            vm.startPrank(who);
            if (kind == 0) {
                try presale.buyWithStable(address(usdt), units, 0) {}
                catch (bytes memory r) {
                    ok = false;
                    _assertExpectedRevert(r);
                }
            } else if (kind == 1) {
                try presale.buyWithStable(address(usdc), usd18, 0) {}
                catch (bytes memory r) {
                    ok = false;
                    _assertExpectedRevert(r);
                }
            } else {
                uint256 value = usd18 * 1e18 / (p8 * 1e10);
                if (value == 0) value = 1;
                try presale.buyWithEther{value: value}(0) {}
                catch (bytes memory r) {
                    ok = false;
                    _assertExpectedRevert(r);
                }
            }
            vm.stopPrank();

            uint256 gained = presale.purchased(who) - userBefore;
            if (ok) {
                assertEq(presale.totalSold() - soldBefore, gained, "totalSold delta != amount credited");
                // the cheapest price (phase 1) gives the upper bound of tokens for the USD actually charged
                uint256 usdCharged = presale.usdContributed(who) - usdBefore;
                assertGt(gained, 0, "successful purchase with no tokens");
                assertLe(gained, usdCharged * 1e6 / PRICE_1, "tokens above the minimum price");
                if (kind != 2) assertEq(usdCharged, usd18, "USD charged != paid");
            } else {
                assertEq(presale.totalSold(), soldBefore, "failed purchase changed totalSold");
                assertEq(gained, 0, "failed purchase credited tokens");
            }

            assertLe(presale.totalSold(), MAX, "totalSold > cap");
            assertEq(presale.totalSold(), _sumSold(), "totalSold != sum of phases");
            assertEq(presale.totalSold(), _sumUsers(), "totalSold != sum of users");
            assertGe(presale.currentPhase(), lastPhase, "phase went back");
            lastPhase = presale.currentPhase();
            assertEq(saleToken.balanceOf(address(presale)), MAX, "custody changed before the claim");
            assertEq(address(presale).balance, 0);
            assertEq(usdt.balanceOf(address(presale)) + usdc.balanceOf(address(presale)), 0);
        }
    }

    /// @dev With no per-wallet limits, a fresh oracle and within the window, the only legitimate reverts of a
    ///      purchase are exhausting the cap (also when the last phase expires) or an amount that does not buy 1 token.
    function _assertExpectedRevert(bytes memory r) internal pure {
        bytes4 sel = bytes4(r);
        assertTrue(
            sel == IPresaleErrors.SoldOut.selector || sel == IPresaleErrors.AmountTooSmall.selector,
            "unexpected revert on purchase"
        );
    }

    /// @dev After allocating random prior purchases (several actors, in phase 1 and, if it filled, in 2), paying
    ///      exactly the cost of the remaining cap sells it all across the phases; any larger amount
    ///      reverts with `SoldOut` without touching the state (never oversells).
    function testFuzz_overbuyRevertsAndExactFillSellsMax(
        uint256 overSeed,
        uint256 partsSeed,
        uint256[4] memory chunkSeeds,
        uint256 fillPhase1,
        uint256 phase2Seed
    ) public {
        uint256 remaining = _preBuys(partsSeed, chunkSeeds, fillPhase1, phase2Seed);
        uint256 soldBefore = presale.totalSold();
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), remaining + bound(overSeed, 1, 5_000_000e6), 0);
        assertEq(presale.totalSold(), soldBefore, "the overbuy changed the state");

        _buyUsdtAs(alice, remaining);
        assertEq(presale.totalSold(), MAX);
        assertEq(_sumUsers(), MAX);
        assertEq(_sumSold(), MAX);
        assertEq(presale.currentPhase(), 2);
    }

    /// @dev Random prior purchases; returns what was spent and what it costs to fill the cap (6-dec units).
    function _preBuys(uint256 partsSeed, uint256[4] memory chunkSeeds, uint256 fillPhase1, uint256 phase2Seed)
        internal
        returns (uint256 remaining)
    {
        // cost of each phase in USDT units (6 dec); all prices divide the cap exactly
        uint256 cost1 = P1_CAP * PRICE_1 / 1e6 / 1e12;
        uint256 cost2 = P2_CAP * PRICE_2 / 1e6 / 1e12;
        uint256 cost3 = (MAX - P1_CAP - P2_CAP) * PRICE_3 / 1e6 / 1e12;
        uint256 spent;

        // phase 1: between 1 and 4 purchases by different actors; with an even `fillPhase1` it is filled exactly
        uint256 left1 = fillPhase1 % 2 == 0 ? cost1 : bound(fillPhase1, 0, cost1);
        uint256 parts = bound(partsSeed, 1, 4);
        for (uint256 i; i < parts; i++) {
            uint256 chunk = i == parts - 1 ? left1 : bound(chunkSeeds[i], 0, left1);
            left1 -= chunk;
            if (chunk > 0) _buyUsdtAs(actors[i], chunk);
            spent += chunk;
        }
        // phase 2 (only if 1 is full): multiples of 3 units so that at USD 0.015 no dust is left
        if (spent == cost1) {
            uint256 chunk2 = 3 * bound(phase2Seed, 0, cost2 / 3);
            if (chunk2 > 0) _buyUsdtAs(actors[3], chunk2);
            spent += chunk2;
        }

        remaining = cost1 + cost2 + cost3 - spent;
    }

    function _buyUsdtAs(address who, uint256 amount) internal {
        vm.prank(who);
        presale.buyWithStable(address(usdt), amount, 0);
    }

    /* ---------------------------- vesting: several claims over time ---------------------------- */

    /// @dev Two buyers (USDT and ETH, with phase crossing), fixed or automatic TGE and several claims at
    ///      random instants: `claimable` matches what has vested, the claimed amount is monotonic, never
    ///      exceeds the ideal bound or the purchase, and after vesting exactly the purchased amount is claimed.
    function testFuzz_vestingMultipleClaimsNeverExceedPurchased(
        uint256 usdtUnits,
        uint256 ethUsd,
        uint256 tgeMode,
        uint256 tgeOffset,
        uint256[6] memory dts,
        uint256 rounds,
        uint256 finalSeed
    ) public {
        _buyUsdt(alice, bound(usdtUnits, 10e6, 6_000e6));
        uint256 value = bound(ethUsd, 10e18, 6_000e18) * 1e18 / (ETH_PRICE * 1e10);
        vm.prank(bob);
        presale.buyWithEther{value: value}(0);

        uint256 tge = end + presale.MAX_CLAIM_START_DELAY();
        tgeMode = bound(tgeMode, 0, 1);
        if (tgeMode == 1) {
            tge = end + bound(tgeOffset, 0, presale.MAX_CLAIM_START_DELAY());
            presale.setClaimStart(tge);
        }

        uint256 totalAlice = presale.purchased(alice);
        uint256 totalBob = presale.purchased(bob);
        assertEq(totalAlice + totalBob, presale.totalSold());

        rounds = bound(rounds, 1, 6);
        uint256 t = tge;
        for (uint256 r; r < rounds; r++) {
            t += bound(dts[r], 0, 45 days);
            vm.warp(t);
            _claimAndCheck(alice, tge, totalAlice);
            _claimAndCheck(bob, tge, totalBob);
            assertEq(presale.totalClaimed(), presale.claimed(alice) + presale.claimed(bob));
            assertLe(presale.totalClaimed(), presale.totalSold());
            assertGe(saleToken.balanceOf(address(presale)), presale.totalSold() - presale.totalClaimed());
        }

        vm.warp(tge + presale.VESTING_DURATION() + bound(finalSeed, 0, 365 days));
        _claimAndCheck(alice, tge, totalAlice);
        _claimAndCheck(bob, tge, totalBob);
        assertEq(presale.claimed(alice), totalAlice, "alice did not claim everything");
        assertEq(presale.claimed(bob), totalBob, "bob did not claim everything");
        assertEq(saleToken.balanceOf(alice), totalAlice);
        assertEq(saleToken.balanceOf(bob), totalBob);
        assertEq(presale.totalClaimed(), presale.totalSold());
        assertEq(presale.claimable(alice) + presale.claimable(bob), 0);
    }

    function _claimAndCheck(address who, uint256 tge, uint256 total) internal {
        uint256 elapsed = vm.getBlockTimestamp() - tge;
        uint256 duration = 90 days; // docs/TOKENOMICS.md: literal, not the contract value
        uint256 beforeClaimed = presale.claimed(who);
        uint256 pending = presale.claimable(who);
        // formula independent of the library: TGE + linear remainder, capped at the total
        uint256 atTge = total * presale.TGE_BPS() / VestingMath.BPS;
        uint256 vested = elapsed >= duration ? total : atTge + (total - atTge) * elapsed / duration;
        assertEq(pending, vested - beforeClaimed, "claimable != vested - claimed");

        if (pending > 0) {
            vm.prank(who);
            presale.claim();
        }
        uint256 afterClaimed = presale.claimed(who);
        assertGe(afterClaimed, beforeClaimed, "claimed amount decreased");
        assertLe(afterClaimed, total, "claimed > purchased");
        assertEq(afterClaimed, vested, "claimed != vested");
        assertEq(saleToken.balanceOf(who), afterClaimed);
        // ideal bound independent of the library: tge + linear remainder, rounding down
        uint256 el = elapsed > duration ? duration : elapsed;
        assertLe(
            afterClaimed * VestingMath.BPS * duration,
            total * (presale.TGE_BPS() * duration + (VestingMath.BPS - presale.TGE_BPS()) * el),
            "exceeds the ideal"
        );
        assertEq(presale.claimable(who), 0);
    }
}
