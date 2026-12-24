// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {stdError} from "forge-std/Test.sol";
import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

contract PresaleFuzzTest is PresaleBase {
    function _deployMain() internal override returns (Presale) {
        return _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
    }

    uint256 internal constant COST_P1 = 100_000 ether; // USD (18 dec) it costs to fill phase 1
    uint256 internal constant COST_P2 = 150_000 ether;
    uint256 internal constant COST_P3 = 200_000 ether;
    uint256 internal constant COST_ALL = COST_P1 + COST_P2 + COST_P3;
    // USD (18 dec) that 1 minimum unit of USDT (6 dec) is worth
    uint256 internal constant USDT_UNIT = 1e12;

    address internal carol = makeAddr("carol");
    address internal dave = makeAddr("dave");
    address[4] internal actors;

    // ghost accounting of what was paid
    uint256 internal paidUsdt;
    uint256 internal paidUsdc;
    uint256 internal paidEth;
    uint256 internal lastPhase;

    function setUp() public override {
        super.setUp();
        actors = [alice, bob, carol, dave];
        for (uint256 i; i < 4; i++) {
            usdt.mint(actors[i], 1e15);
            usdc.mint(actors[i], 1e9 ether);
            vm.deal(actors[i], 1e5 ether);
            vm.startPrank(actors[i]);
            usdt.approve(address(presale), type(uint256).max);
            usdc.approve(address(presale), type(uint256).max);
            vm.stopPrank();
        }
    }

    /* --------------------------------- helpers -------------------------------- */

    /// @dev Phase that will serve the next purchase (3 = sold out), with the same rule as the contract.
    function _effectivePhase() internal view returns (uint256 i) {
        i = presale.currentPhase();
        uint256 ts = vm.getBlockTimestamp();
        while (i < 3) {
            (uint256 cap,, uint256 endT, uint256 sold) = presale.phases(i);
            if (sold < cap && ts < endT) break;
            i++;
        }
    }

    function _price(uint256 i) internal view returns (uint256 p) {
        (, p,,) = presale.phases(i);
    }

    /// @dev Lower bound of the USD (18 dec) that covers all the remaining cap from phase `from`.
    function _remainingCostFloor(uint256 from) internal view returns (uint256 total) {
        for (uint256 j = from; j < 3; j++) {
            (uint256 cap, uint256 p,, uint256 sold) = presale.phases(j);
            total += (cap - sold) * p / 1e6;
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

    function _checkConservation() internal {
        assertEq(presale.totalSold(), _sumSold(), "totalSold != sum phases");
        assertEq(presale.totalSold(), _sumUsers(), "totalSold != sum users");
        assertLe(presale.totalSold(), MAX, "totalSold > max");
        assertGe(presale.currentPhase(), lastPhase, "phase went back");
        lastPhase = presale.currentPhase();
    }

    /// @dev One pseudo-random purchase. Returns whether it succeeded.
    function _step(uint256 h) internal returns (bool ok) {
        address who = actors[h % 4];
        uint256 kind = (h >> 8) % 3; // 0 usdt, 1 usdc, 2 eth
        uint256 ts = vm.getBlockTimestamp() + ((h >> 16) % 900);
        vm.warp(ts > end ? end : ts);
        feed.set(feed.price(), vm.getBlockTimestamp());

        uint256 units = bound(h >> 64, 1e6, 10 ** (7 + (h >> 40) % 6)); // 1 to 1e6 USD in 6 dec
        uint256 usd18 = units * USDT_UNIT;
        uint256 value;
        if (kind == 2) {
            value = usd18 * 1e18 / (uint256(feed.price()) * 1e10);
            usd18 = value * uint256(feed.price()) * 1e10 / 1e18; // what the contract will credit
        }

        uint256 idx = _effectivePhase();
        uint256 balBefore = presale.purchased(who);
        uint256 soldBefore = presale.totalSold();
        uint256 price = idx < 3 ? _price(idx) : 0;
        uint256 floorCost = idx < 3 ? _remainingCostFloor(idx) : 0;

        bytes memory err;
        vm.startPrank(who);
        if (kind == 0) {
            try presale.buyWithStable(address(usdt), units, 0) {
                ok = true;
                paidUsdt += units;
            } catch (bytes memory e) {
                err = e;
            }
        } else if (kind == 1) {
            try presale.buyWithStable(address(usdc), usd18, 0) {
                ok = true;
                paidUsdc += usd18;
            } catch (bytes memory e) {
                err = e;
            }
        } else {
            try presale.buyWithEther{value: value}(0) {
                ok = true;
                paidEth += value;
            } catch (bytes memory e) {
                err = e;
            }
        }
        vm.stopPrank();

        if (ok) {
            uint256 tokens = presale.purchased(who) - balBefore;
            assertGt(tokens, 0, "bought zero");
            assertEq(presale.totalSold(), soldBefore + tokens);
            // rounding in favor of the protocol: receives no more than their USD pays for at the cheapest phase touched
            assertLe(tokens * price, usd18 * 1e6, "received more than paid");
        } else {
            // only SoldOut / AmountTooSmall are expected, with no effects
            assertEq(presale.totalSold(), soldBefore, "state changed on revert");
            assertEq(presale.purchased(who), balBefore);
            bytes4 sel = bytes4(err);
            if (idx == 3) {
                assertEq(sel, IPresaleErrors.SoldOut.selector);
            } else if (sel == IPresaleErrors.SoldOut.selector) {
                assertGt(usd18, floorCost, "SoldOut with capacity left");
            } else {
                assertEq(sel, IPresaleErrors.AmountTooSmall.selector);
                assertLt(usd18 * 1e6, price, "AmountTooSmall but payable");
            }
        }
        _checkConservation();
    }

    /* ------------------- 1. properties of _allocate via purchases ------------------ */

    function testFuzz_allocateProperties(uint256 seed, uint256 n, uint256 ethPrice) public {
        n = bound(n, 1, 14);
        feed.set(int256(bound(ethPrice, 100e8, 10_000e8)), vm.getBlockTimestamp());
        vm.warp(start);
        for (uint256 i; i < n; i++) {
            _step(uint256(keccak256(abi.encode(seed, i))));
        }
        // funds reach the receiver in full and the presale holds nothing
        assertEq(usdt.balanceOf(receiver), paidUsdt);
        assertEq(usdc.balanceOf(receiver), paidUsdc);
        assertEq(receiver.balance, paidEth);
        assertEq(usdt.balanceOf(address(presale)), 0);
        assertEq(usdc.balanceOf(address(presale)), 0);
        assertEq(address(presale).balance, 0);
        assertEq(saleToken.balanceOf(address(presale)), MAX);
    }

    /// @dev Long sequences that sell out the sale: conservation and the limit hold.
    function testFuzz_allocateUntilSoldOut(uint256 seed) public {
        feed.set(int256(2000e8), vm.getBlockTimestamp());
        vm.warp(start);
        // affordable initial purchase: without it, a seed whose first amounts exceed the total cost of the
        // sale reverts with SoldOut until the phases expire and no purchase succeeds (seed 219788)
        vm.prank(alice);
        presale.buyWithStable(address(usdt), 100e6, 0);
        paidUsdt += 100e6;
        _checkConservation();
        uint256 successes = 1;
        for (uint256 i; i < 40; i++) {
            // large amounts: 1e6 USD sell out the sale at once, so an intermediate size is used
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            if (_step(h)) successes++;
            if (presale.totalSold() == MAX) break;
        }
        assertGt(successes, 0, "no purchase succeeded");
        assertLe(presale.totalSold(), MAX);
    }

    /* --------------------- 2. phase crossing around the cap -------------------- */

    /// @dev Independent (closed-form) model of the scenario: phase 1 with `k * 100` tokens left to sell.
    function _model(uint256 u, uint256 k)
        internal
        pure
        returns (bool soldOut, uint256 t0, uint256 t1, uint256 t2, uint256 phaseAfter)
    {
        uint256 r = k * 100;
        if (u * 100 <= r) return (false, u * 100, 0, 0, 0);
        t0 = r;
        uint256 rem = u - k;
        uint256 w2 = rem * 1e6 / PRICE_2;
        if (w2 <= PHASE_CAP) return (false, t0, w2, 0, 1);
        t1 = PHASE_CAP;
        uint256 w3 = (rem - COST_P2) * 1e6 / PRICE_3;
        if (w3 <= PHASE_CAP) return (false, t0, t1, w3, 2);
        return (true, 0, 0, 0, 0);
    }

    function _preSell(uint256 k) internal {
        // leaves `k * 100` tokens to sell in phase 1 (at USD 0.010 each token is `k` wei of USD)
        vm.warp(start);
        vm.prank(bob);
        usdc.approve(address(presale), type(uint256).max);
        usdc.mint(bob, COST_ALL * 2);
        vm.prank(bob);
        presale.buyWithStable(address(usdc), COST_P1 - k, 0);
        (,,, uint256 sold) = presale.phases(0);
        assertEq(sold, PHASE_CAP - k * 100);
    }

    function _pickAmount(uint256 k, uint256 mode, uint256 jitter, uint256 wide) internal pure returns (uint256 u) {
        uint256 sel = mode % 4;
        if (sel == 3) return bound(wide, 1, k + COST_P2 + COST_P3 + 10_000 ether);
        uint256 base = sel == 0 ? k : sel == 1 ? k + COST_P2 : k + COST_P2 + COST_P3;
        u = base + bound(jitter, 0, 4); // 2 is subtracted below: base - 2 .. base + 2
        u = u > 2 ? u - 2 : 1;
    }

    function _assertCrossing(uint256 k, uint256 u, uint256 t0, uint256 t1, uint256 t2, uint256 phaseAfter) internal {
        (,,, uint256 s0) = presale.phases(0);
        (,,, uint256 s1) = presale.phases(1);
        (,,, uint256 s2) = presale.phases(2);
        assertEq(presale.purchased(alice), t0 + t1 + t2, "alice tokens");
        assertEq(s0, PHASE_CAP - k * 100 + t0);
        assertEq(s1, t1);
        assertEq(s2, t2);
        assertEq(presale.currentPhase(), phaseAfter);
        assertEq(presale.totalSold(), s0 + s1 + s2);
        assertLe(presale.totalSold(), MAX);
        // receives no more than their USD pays for at the cheapest price touched (phase 1)
        assertLe((t0 + t1 + t2) * PRICE_1, u * 1e6);
        assertEq(usdc.balanceOf(receiver), (COST_P1 - k) + u);
    }

    function testFuzz_crossingAroundCap(uint256 magSeed, uint256 kSeed, uint256 mode, uint256 jitter, uint256 wide)
        public
    {
        uint256 k = bound(kSeed, 1, 10 ** bound(magSeed, 1, 22)); // 1 .. 1e22 wei of USD (< COST_P1)
        _preSell(k);
        uint256 u = _pickAmount(k, mode, jitter, wide);

        (bool soldOut, uint256 t0, uint256 t1, uint256 t2, uint256 phaseAfter) = _model(u, k);
        vm.prank(alice);
        if (soldOut) {
            vm.expectRevert(IPresaleErrors.SoldOut.selector);
            presale.buyWithStable(address(usdc), u, 0);
            return;
        }
        presale.buyWithStable(address(usdc), u, 0);
        _assertCrossing(k, u, t0, t1, t2, phaseAfter);
    }

    /// @dev Phase close with rounding: the cost (rounded up) of the remaining cap can equal the USD
    ///      left over (branch `cost >= remaining`). The buyer gets the whole cap and does not move to the next phase.
    function test_crossingWhenCostEqualsRemaining() public {
        vm.warp(start + 1000); // phase 1 expired: phase 2 (USD 0.015) serves
        vm.startPrank(bob);
        usdc.mint(bob, COST_ALL);
        usdc.approve(address(presale), type(uint256).max);
        presale.buyWithStable(address(usdc), COST_P2 - 1, 0);
        vm.stopPrank();
        (uint256 cap,,, uint256 sold) = presale.phases(1);
        assertEq(cap - sold, 67); // 67 wei of token remain

        // 2 wei of USD are enough for 133 > 67 wei of token: the cap is bought (cost 2 wei) and nothing is left over
        vm.prank(alice);
        presale.buyWithStable(address(usdc), 2, 0);
        assertEq(presale.purchased(alice), 67);
        assertEq(presale.currentPhase(), 1);
        (,,, uint256 s3) = presale.phases(2);
        assertEq(s3, 0);
    }

    function testFuzz_crossingWithRoundingLeftover(uint256 dSeed, uint256 uSeed) public {
        vm.warp(start + 1000);
        uint256 d = bound(dSeed, 1, 10_000);
        vm.startPrank(bob);
        usdc.mint(bob, COST_ALL);
        usdc.approve(address(presale), type(uint256).max);
        presale.buyWithStable(address(usdc), COST_P2 - d, 0);
        vm.stopPrank();
        (uint256 cap,,, uint256 sold) = presale.phases(1);
        uint256 avail = cap - sold;

        uint256 u = bound(uSeed, 1, 100_000);
        uint256 w = u * 1e6 / PRICE_2;
        uint256 expTokens;
        uint256 expPhase = 1;
        if (w <= avail) {
            expTokens = w;
        } else {
            uint256 cost = (avail * PRICE_2 + 1e6 - 1) / 1e6;
            assertGe(u, cost, "cost above paid");
            expTokens = avail + (u - cost) * 1e6 / PRICE_3;
            if (u > cost) expPhase = 2;
        }
        vm.prank(alice);
        presale.buyWithStable(address(usdc), u, 0);
        assertEq(presale.purchased(alice), expTokens);
        assertEq(presale.currentPhase(), expPhase);
        // regardless of rounding: never more tokens than USD / phase 2 price
        assertLe(expTokens * PRICE_2, u * 1e6);
    }

    /// @dev Purchase that uses up exactly the total: ends SoldOut and not a single token is left.
    function testFuzz_exactExhaustion(uint256 magSeed, uint256 kSeed) public {
        uint256 k = bound(kSeed, 1, 10 ** bound(magSeed, 1, 22));
        _preSell(k);
        vm.prank(alice);
        presale.buyWithStable(address(usdc), k + COST_P2 + COST_P3, 0);
        assertEq(presale.totalSold(), MAX);
        assertEq(presale.currentPhase(), 2);

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdc), 1 ether, 0);

        assertEq(presale.purchased(alice), k * 100 + 2 * PHASE_CAP);
    }

    function test_exactExhaustionFromZeroAllStables() public {
        vm.warp(start);
        _buyUsdt(alice, 450_000e6);
        assertEq(presale.totalSold(), MAX);
        assertEq(presale.purchased(alice), MAX);
        assertEq(presale.currentPhase(), 2);

        vm.prank(bob);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 1, 0);
    }

    function test_exactExhaustionOneUnitOverReverts() public {
        vm.warp(start);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        vm.prank(alice);
        presale.buyWithStable(address(usdt), 450_000e6 + 1, 0);
        // just below: passes and leaves tokens unsold
        _buyUsdt(alice, 450_000e6 - 1);
        assertLt(presale.totalSold(), MAX);
        // the tokens of 1 USDT unit at USD 0.02 remain unsold = 50e12 wei
        assertEq(MAX - presale.totalSold(), 5e13);
    }

    function test_crossingTwoPhasesInOnePurchase() public {
        vm.warp(start);
        // 100k fill F1, 150k fill F2, 50k buy 2.5M in F3
        _buyUsdt(alice, 300_000e6);
        assertEq(presale.purchased(alice), 2 * PHASE_CAP + 2_500_000 ether);
        assertEq(presale.currentPhase(), 2);
        (,,, uint256 s2) = presale.phases(2);
        assertEq(s2, 2_500_000 ether);
    }

    /* ----------------------------- 3. time limits ---------------------------- */

    function test_timeWindowExactBoundaries() public {
        vm.warp(start - 1);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleNotStarted.selector);
        presale.buyWithStable(address(usdt), 1e6, 0);

        vm.warp(start);
        _buyUsdt(alice, 10e6); // startingTime inclusive
        vm.warp(end);
        feed.set(int256(ETH_PRICE), end);
        // at endingTime phase 3 has already expired (start + 3000 < end): SoldOut, not SaleEnded
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 1e6, 0);

        vm.warp(end + 1);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleEnded.selector);
        presale.buyWithStable(address(usdt), 1e6, 0);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleEnded.selector);
        presale.buyWithEther{value: 1 ether}(0);
    }

    /// @dev If the last phase lasts until `endingTime`, a purchase at `endingTime` is valid and `endingTime + 1` is not.
    function test_buyAtEndingTimeWhenLastPhaseReachesIt() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[2].endTime = end;
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);

        vm.warp(end - 1);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 20e6, 0);
        assertEq(p.purchased(alice), 1000 ether);

        // at endingTime phase 3 expires by time (>=): SoldOut, even though the window is still open
        vm.warp(end);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 1e6, 0);

        vm.warp(end + 1);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleEnded.selector);
        p.buyWithStable(address(usdt), 1e6, 0);
    }

    function test_claimBoundaryAtEndingTime() public {
        vm.warp(start);
        _buyUsdt(alice, 10e6);
        uint256 tge = end + presale.MAX_CLAIM_START_DELAY();
        vm.warp(end); // the end of the sale no longer opens the claim: the TGE governs
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, tge));
        presale.claim();
        vm.warp(_fullyVestedTime());
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), 1000 ether);
    }

    function testFuzz_phaseEndTimeBoundaries(uint256 iSeed, uint256 offSeed) public {
        uint256 i = bound(iSeed, 0, 2);
        uint256 off = bound(offSeed, 0, 2); // -1, 0, +1
        (,, uint256 endT,) = presale.phases(i);
        vm.warp(endT + off - 1);

        // expected phase: the first whose endTime is strictly after the current instant
        uint256 ts = vm.getBlockTimestamp();
        uint256 exp = 3;
        for (uint256 j; j < 3; j++) {
            (,, uint256 e,) = presale.phases(j);
            if (ts < e) {
                exp = j;
                break;
            }
        }
        feed.set(int256(ETH_PRICE), ts);
        if (exp == 3) {
            vm.prank(alice);
            vm.expectRevert(IPresaleErrors.SoldOut.selector);
            presale.buyWithStable(address(usdt), 1e6, 0);
            return;
        }
        uint256 p = _price(exp);
        _buyUsdt(alice, 100e6); // USD 100
        assertEq(presale.currentPhase(), exp);
        assertEq(presale.purchased(alice), 100e18 * 1e6 / p);

        vm.prank(alice);
        presale.buyWithEther{value: 1 ether}(0);
        assertEq(presale.currentPhase(), exp);
    }

    /* ------------------------------------ 4. funding ------------------------------ */

    function testFuzz_fundingThreshold(uint256 funded) public {
        funded = bound(funded, 0, 2 * MAX);
        MockERC20 token = new MockERC20("S2", "S2", 18);
        Presale p = _deployNoLimits(address(token), address(usdt), receiver, _phases());
        token.mint(address(p), funded);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
        vm.warp(start);

        vm.prank(alice);
        if (funded < MAX) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PresaleNotFunded.selector, funded, MAX));
            p.buyWithStable(address(usdt), 10e6, 0);
            vm.prank(alice);
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PresaleNotFunded.selector, funded, MAX));
            p.buyWithEther{value: 1 ether}(0);
        } else {
            p.buyWithStable(address(usdt), 10e6, 0);
            assertEq(p.purchased(alice), 1000 ether);
        }
    }

    /// @dev The owner cannot take out the sale token through the emergency withdrawal, so cannot leave
    ///      the presale unfunded: purchasing keeps working with any withdrawal attempt.
    function testFuzz_emergencyWithdrawCannotBreakFunding(uint256 x) public {
        x = bound(x, 0, type(uint256).max);
        vm.warp(start);
        vm.expectRevert(IPresaleErrors.SaleTokenNotWithdrawable.selector);
        presale.emergencyERC20Withdraw(address(saleToken), x);

        assertEq(saleToken.balanceOf(address(presale)), MAX);
        _buyUsdt(alice, 10e6);
        assertEq(presale.purchased(alice), 1000 ether);
    }

    /// @dev What is owed to buyers cannot be withdrawn during the sale: the attempt reverts, new
    ///      purchases continue and what was already bought remains claimable.
    function testFuzz_withdrawDuringSaleKeepsPurchasesAndOwed(uint256 usdUnits, uint256 x) public {
        usdUnits = bound(usdUnits, 1e6, 100_000e6);
        vm.warp(start);
        _buyUsdt(alice, usdUnits);
        uint256 owed = presale.purchased(alice);
        x = bound(x, 0, MAX);

        vm.expectRevert(IPresaleErrors.SaleTokenNotWithdrawable.selector);
        presale.emergencyERC20Withdraw(address(saleToken), x);
        vm.expectRevert(IPresaleErrors.SaleNotEnded.selector);
        presale.withdrawUnsold();

        _buyUsdt(bob, 10e6);
        assertGt(presale.purchased(bob), 0);

        vm.warp(_fullyVestedTime());
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), owed);
    }

    /* ------------------------------------ 5. oracle ------------------------------- */

    function testFuzz_oracleChecksInOrder(
        uint256 priceSeed,
        uint256 ageSeed,
        uint256 zeroTs,
        uint256 roundSeed,
        uint256 answeredSeed
    ) public {
        vm.warp(start);
        int256 price = int256(bound(priceSeed, 0, 2e11)) - 1e11; // negative, zero and positive
        uint256 ts = vm.getBlockTimestamp();
        uint256 updatedAt = zeroTs % 8 == 0 ? 0 : ts - bound(ageSeed, 0, 14_400);
        uint80 roundId = uint80(bound(roundSeed, 1, 1e6));
        uint80 answered = uint80(bound(answeredSeed, 0, 1e6));
        feed.set(price, updatedAt);
        feed.setRounds(roundId, answered);

        // check order: price, staleness, round
        bool reverts = true;
        if (price <= 0) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidOraclePrice.selector, price));
        } else if (updatedAt == 0 || ts - updatedAt > presale.MAX_ORACLE_STALENESS()) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, updatedAt));
        } else if (answered < roundId) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOracleRound.selector, roundId, answered));
        } else {
            reverts = false;
        }
        uint256 got = presale.getEtherPrice();
        if (!reverts) assertEq(got, uint256(price) * 1e10);
    }

    function testFuzz_oracleBadFeedBlocksEtherPurchase(uint256 priceSeed, uint256 ageSeed) public {
        vm.warp(start);
        int256 price = int256(bound(priceSeed, 0, 2e11)) - 1e11;
        uint256 age = bound(ageSeed, 0, 14_400);
        uint256 ts = vm.getBlockTimestamp();
        uint256 maxAge = presale.MAX_ORACLE_STALENESS();
        feed.set(price, ts - age);

        vm.prank(alice);
        if (price <= 0) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidOraclePrice.selector, price));
        } else if (age > maxAge) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, ts - age));
        }
        presale.buyWithEther{value: 1 ether}(0);
        if (price > 0 && age <= maxAge) {
            // 1 ETH at `price` USD and at USD 0.010 per token
            assertEq(presale.purchased(alice), uint256(price) * 1e10 * 100);
            assertEq(receiver.balance, 1 ether);
        } else {
            assertEq(presale.totalSold(), 0);
            assertEq(receiver.balance, 0);
        }
    }

    function test_oracleStalenessAtExactLimit() public {
        vm.warp(start);
        uint256 ts = vm.getBlockTimestamp();
        uint256 s = presale.MAX_ORACLE_STALENESS();
        feed.set(int256(ETH_PRICE), ts - s + 1);
        presale.getEtherPrice(); // just below
        feed.set(int256(ETH_PRICE), ts - s);
        presale.getEtherPrice(); // exact
        feed.set(int256(ETH_PRICE), ts - s - 1);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, ts - s - 1));
        presale.getEtherPrice();
    }

    /// @dev Documents: a future timestamp (faulty feed) reverts with an arithmetic Panic, not with
    ///      `StaleOraclePrice`. It fails closed, but the error is unclear.
    function test_oracleFutureTimestampRevertsWithPanic() public {
        feed.set(int256(ETH_PRICE), vm.getBlockTimestamp() + 1);
        vm.expectRevert(stdError.arithmeticError);
        presale.getEtherPrice();
    }

    /// @dev Documents: an astronomical price overflows `price * 1e10` (Panic). Unrealistic for an ETH/USD feed.
    function test_oraclePriceOverflowRevertsWithPanic() public {
        feed.set(type(int256).max, vm.getBlockTimestamp());
        vm.expectRevert(stdError.arithmeticError);
        presale.getEtherPrice();
        feed.set(int256(type(uint256).max / 1e10), vm.getBlockTimestamp());
        assertEq(presale.getEtherPrice(), (type(uint256).max / 1e10) * 1e10);
    }

    /* ------------------------------------ 6. claim --------------------------------- */

    function testFuzz_claimAfterSaleMatchesTotalSold(uint256 a, uint256 b, uint256 c, uint256 d, uint256 t) public {
        vm.warp(start + bound(t, 0, 2999));
        uint256[4] memory amts = [a, b, c, d];
        for (uint256 i; i < 4; i++) {
            amts[i] = bound(amts[i], 1e6, 50_000e6);
            _buyUsdt(actors[i], amts[i]);
        }
        uint256 sold = presale.totalSold();
        assertEq(sold, _sumUsers());

        vm.warp(_fullyVestedTime());
        uint256 claimedSum;
        for (uint256 i; i < 4; i++) {
            uint256 owed = presale.purchased(actors[i]);
            vm.prank(actors[i]);
            presale.claim();
            assertEq(saleToken.balanceOf(actors[i]), owed);
            claimedSum += owed;

            vm.prank(actors[i]);
            vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
            presale.claim();
        }
        assertEq(claimedSum, sold);
        assertEq(presale.totalClaimed(), sold);
        assertEq(saleToken.balanceOf(address(presale)), MAX - sold);

        // a third party with no purchases cannot claim
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
        presale.claim();

        // the surplus is exactly the unsold amount
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX - sold);
        assertEq(saleToken.balanceOf(address(presale)), 0);
    }

    /* ------------------------------ 7. "unreachable" branches ------------------------ */

    /// @dev `totalSold > maxSellingAmount` is unreachable: totalSold == sum(phases.sold), each phase
    ///      satisfies sold <= cap (wanted <= available) and the constructor requires sum(cap) == maxSellingAmount.
    ///      This test verifies it with the limit taken to the extreme (sale sold out).
    function test_totalSoldNeverExceedsMaxAtExhaustion() public {
        vm.warp(start);
        _buyUsdt(alice, 450_000e6);
        assertEq(presale.totalSold(), MAX);
        for (uint256 i; i < 3; i++) {
            (uint256 cap,,, uint256 sold) = presale.phases(i);
            assertEq(sold, cap);
        }
    }
}
