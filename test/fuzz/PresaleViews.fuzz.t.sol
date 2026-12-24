// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Vm} from "forge-std/Vm.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Properties of `Presale` views and quotes: quote/purchase equivalence,
///         status other than `Ok`, views that do not revert and are read-only, and `saleStatus`/`userInfo` invariants.
/// @dev Small phases (USD 2,000, 3,000 and 4,000; 600,000 tokens total) with the real limits (10 and 5,000 USD) so that
///      prior purchase sequences leave partial, crossed or exhausted phases. The quoting buyer
///      (`eve`) has no prior contributions, so the per-wallet limits do not interfere.
contract PresaleViewsFuzzTest is PresaleBase {
    uint256 internal constant LOCAL_CAP = 200_000 ether;
    uint256 internal constant LOCAL_MAX = 3 * LOCAL_CAP;

    address[4] internal actors;
    address internal eve;

    function _deployMain() internal override returns (Presale) {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = LOCAL_CAP; // USD 2,000
        ph[1].cap = LOCAL_CAP; // USD 3,000
        ph[2].cap = LOCAL_CAP; // USD 4,000
        return new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(feed),
            LOCAL_MAX,
            start,
            end,
            IPresale.BuyLimits(MIN_BUY, MAX_WALLET),
            ph
        );
    }

    function setUp() public override {
        super.setUp();
        vm.warp(start);
        feed.set(int256(ETH_PRICE), vm.getBlockTimestamp());
        eve = makeAddr("eve");
        actors = [alice, bob, makeAddr("carol"), makeAddr("dave")];
        address[5] memory all = [alice, bob, actors[2], actors[3], eve];
        for (uint256 i; i < 5; i++) {
            usdt.mint(all[i], 1e15);
            usdc.mint(all[i], 1e9 ether);
            vm.deal(all[i], 1e7 ether);
            vm.startPrank(all[i]);
            usdt.approve(address(presale), type(uint256).max);
            usdc.approve(address(presale), type(uint256).max);
            vm.stopPrank();
        }
    }

    /* --------------------------------- helpers -------------------------------- */

    function _r(uint256 seed, uint256 i, uint256 salt) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed, i, salt)));
    }

    /// @dev Random prior purchases by other users (USDT) with time jumps; reverts are ignored.
    function _prior(uint256 seed, uint256 n) internal {
        n = bound(n, 0, 40);
        for (uint256 i; i < n; i++) {
            address who = actors[_r(seed, i, 0) % 4];
            uint256 mode = _r(seed, i, 1) % 4;
            uint256 usd;
            if (mode == 0) usd = MIN_BUY;
            else if (mode == 1) usd = MAX_WALLET - presale.usdContributed(who);
            else if (mode == 2) usd = 1_000e18 + _r(seed, i, 2) % 2_000e18;
            else usd = MIN_BUY + _r(seed, i, 2) % MAX_WALLET;

            if (_r(seed, i, 3) % 4 == 0) {
                uint256 t = vm.getBlockTimestamp() + _r(seed, i, 4) % 600;
                vm.warp(t > end ? end : t);
            }
            feed.set(int256(ETH_PRICE), vm.getBlockTimestamp());
            vm.prank(who);
            try presale.buyWithStable(address(usdt), usd / 1e12, 0) {} catch {}
        }
    }

    /// @dev Sells out the sale: alice USD 5,000 (phases 0 and 1) and bob USD 4,000 (phase 2).
    function _fillAll() internal {
        vm.warp(start);
        _buyUsdt(alice, 5_000e6);
        _buyUsdt(bob, 4_000e6);
        assertEq(presale.totalSold(), LOCAL_MAX);
    }

    /// @dev Leaves the presale balance at `LOCAL_MAX - 1` (not fully funded).
    function _drain() internal {
        uint256 bal = saleToken.balanceOf(address(presale));
        vm.prank(address(presale));
        saleToken.transfer(address(0xdead), bal - (LOCAL_MAX - 1));
    }

    function _quote(uint256 kind, uint256 amount) internal view returns (IPresale.Quote memory) {
        if (kind == 2) return presale.quoteEther(amount);
        return presale.quoteStable(kind == 0 ? address(usdt) : address(usdc), amount);
    }

    /// @dev Payment amount (kind 0 USDT, 1 USDC, 2 ETH) whose USD falls between `MIN_BUY` and `MAX_WALLET`.
    function _amountFor(uint256 kind, uint256 seed) internal view returns (uint256) {
        if (kind == 0) return bound(seed, MIN_BUY / 1e12, MAX_WALLET / 1e12);
        if (kind == 1) return bound(seed, MIN_BUY, MAX_WALLET);
        uint256 p18 = presale.getEtherPrice();
        return bound(seed, (MIN_BUY * 1e18 + p18 - 1) / p18, MAX_WALLET * 1e18 / p18);
    }

    function _paymentToken(uint256 kind) internal view returns (address) {
        return kind == 0 ? address(usdt) : kind == 1 ? address(usdc) : address(0);
    }

    function _buyAsEve(uint256 kind, uint256 amount, uint256 minOut) internal {
        vm.prank(eve);
        if (kind == 2) presale.buyWithEther{value: amount}(minOut);
        else presale.buyWithStable(_paymentToken(kind), amount, minOut);
    }

    /// @dev USD (18 decimals) needed to fully consume all the phases open now (cost rounded up).
    function _openCostUsd() internal view returns (uint256 cost) {
        uint256 ts = vm.getBlockTimestamp();
        for (uint256 i; i < 3; i++) {
            (uint256 cap, uint256 price, uint256 endT, uint256 sold) = presale.phases(i);
            if (ts < endT && sold < cap) cost += ((cap - sold) * price + 1e6 - 1) / 1e6;
        }
    }

    struct Before {
        uint256[3] sold;
        uint256 total;
        uint256 stored;
    }

    function _before() internal view returns (Before memory b) {
        for (uint256 i; i < 3; i++) {
            b.sold[i] = presale.getPhase(i).sold;
        }
        b.total = presale.totalSold();
        b.stored = presale.currentPhase();
    }

    /// @dev With `status == Ok`, the purchase with the same inputs allocates exactly what was quoted.
    function _assertBuyMatchesQuote(IPresale.Quote memory q, uint256 kind, uint256 amount) internal {
        Before memory b = _before();
        vm.recordLogs();
        _buyAsEve(kind, amount, q.tokens); // minTokensOut == quoted: must not revert due to slippage
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(presale.purchased(eve), q.tokens, "allocated tokens != quoted");
        assertEq(presale.totalSold() - b.total, q.tokens, "totalSold");
        for (uint256 i; i < 3; i++) {
            IPresale.Phase memory ph = presale.getPhase(i);
            assertEq(ph.sold - b.sold[i], q.tokensPerPhase[i], "sold per phase != breakdown");
            assertLe(ph.sold, ph.cap, "cap exceeded");
        }
        assertEq(presale.currentPhase(), q.finalPhase, "currentPhase != finalPhase");
        assertEq(presale.usdContributed(eve), q.usdValue, "usdContributed != usdValue");

        uint256 buys;
        uint256 phaseChanges;
        for (uint256 k; k < logs.length; k++) {
            if (logs[k].emitter != address(presale)) continue;
            if (logs[k].topics[0] == IPresale.PhaseChanged.selector) {
                phaseChanges++;
                assertEq(uint256(logs[k].topics[1]), q.finalPhase, "PhaseChanged.newPhase");
            } else if (logs[k].topics[0] == IPresale.TokenBuy.selector) {
                buys++;
                assertEq(address(uint160(uint256(logs[k].topics[2]))), _paymentToken(kind), "event: payment token");
                (uint256 paid, uint256 usd, uint256 tokens, uint256 phase) =
                    abi.decode(logs[k].data, (uint256, uint256, uint256, uint256));
                assertEq(paid, amount, "event: paid");
                assertEq(usd, q.usdValue, "event: usd != quote.usdValue");
                assertEq(tokens, q.tokens, "event: tokens");
                assertEq(phase, q.finalPhase, "event: phase != finalPhase");
            }
        }
        assertEq(buys, 1, "one TokenBuy per purchase");
        assertEq(phaseChanges, q.finalPhase != b.stored ? 1 : 0, "PhaseChanged only if the phase advances");
    }

    /// @dev With `status != Ok`, the purchase reverts with the error matching that status.
    function _assertBuyRevertsFor(IPresale.Quote memory q, uint256 kind, uint256 amount) internal {
        bytes memory err;
        if (q.status == IPresale.QuoteStatus.Paused) {
            err = abi.encodeWithSelector(Pausable.EnforcedPause.selector);
        } else if (q.status == IPresale.QuoteStatus.NotStarted) {
            err = abi.encodeWithSelector(IPresaleErrors.SaleNotStarted.selector);
        } else if (q.status == IPresale.QuoteStatus.Ended) {
            err = abi.encodeWithSelector(IPresaleErrors.SaleEnded.selector);
        } else if (q.status == IPresale.QuoteStatus.NotFunded) {
            err = abi.encodeWithSelector(
                IPresaleErrors.PresaleNotFunded.selector, saleToken.balanceOf(address(presale)), LOCAL_MAX
            );
        } else if (q.status == IPresale.QuoteStatus.SoldOut) {
            assertGt(q.usdValue, _openCostUsd(), "SoldOut with enough USD for the open phases");
            err = abi.encodeWithSelector(IPresaleErrors.SoldOut.selector);
        } else {
            err = abi.encodeWithSelector(IPresaleErrors.AmountTooSmall.selector);
        }
        vm.expectRevert(err);
        _buyAsEve(kind, amount, 0);
    }

    function _checkAgainstBuy(uint256 kind, uint256 amountSeed) internal {
        uint256 amount = _amountFor(kind, amountSeed);
        IPresale.Quote memory q = _quote(kind, amount);
        assertGe(q.usdValue, MIN_BUY);
        assertLe(q.usdValue, MAX_WALLET);
        if (q.status == IPresale.QuoteStatus.Ok) _assertBuyMatchesQuote(q, kind, amount);
        else _assertBuyRevertsFor(q, kind, amount);
    }

    /* ------------------------ 1 and 2: quote/purchase equivalence ------------------------ */

    function testFuzz_quoteStableEqualsBuy(uint256 seed, uint256 n, uint256 amountSeed, bool useUsdc, uint256 tSeed)
        public
    {
        _prior(seed, n);
        vm.warp(bound(tSeed, vm.getBlockTimestamp(), end));
        _checkAgainstBuy(useUsdc ? 1 : 0, amountSeed);
    }

    function testFuzz_quoteEtherEqualsBuy(uint256 seed, uint256 n, uint256 amountSeed, uint256 priceSeed, uint256 tSeed)
        public
    {
        _prior(seed, n);
        vm.warp(bound(tSeed, vm.getBlockTimestamp(), end));
        feed.set(int256(bound(priceSeed, 1e8, 1e12)), vm.getBlockTimestamp()); // ETH from USD 1 to USD 10,000
        _checkAgainstBuy(2, amountSeed);
    }

    /// @dev Near exhaustion, each purchase by `eve` either fits (Ok, possibly crossing phases) or reverts with SoldOut.
    function testFuzz_nearSoldOutQuoteEqualsBuy(uint256 totalSeed, uint256 amountSeed, uint256 kindSeed) public {
        uint256 total = bound(totalSeed, 8_000e18, 9_000e18); // USD sold before (the total sellable is USD 9,000)
        _buyUsdt(alice, 5_000e6);
        _buyUsdt(bob, (total - 5_000e18) / 1e12);
        _checkAgainstBuy(kindSeed % 3, amountSeed);
    }

    /// @dev With the last phase filled to different levels, `eve` crosses or sells out; both branches show up in a run.
    function test_nearSoldOutReachesBothOutcomes() public {
        _buyUsdt(alice, 5_000e6);
        _buyUsdt(bob, 3_990e6); // USD 10 left
        IPresale.Quote memory ok = presale.quoteStable(address(usdt), 10e6);
        assertEq(uint8(ok.status), uint8(IPresale.QuoteStatus.Ok));
        IPresale.Quote memory out = presale.quoteStable(address(usdt), 11e6);
        assertEq(uint8(out.status), uint8(IPresale.QuoteStatus.SoldOut));
        _assertBuyRevertsFor(out, 0, 11e6);
    }

    /* ------------------------ 3: statuses other than Ok and priority ------------------------ */

    /// @dev Pause, date and funding combine at random; the quoted status and the purchase error follow the
    ///      order Paused, NotStarted, Ended, NotFunded, and then SoldOut.
    function testFuzz_blockerPriorityMatchesBuy(
        uint256 seed,
        uint256 n,
        uint256 amountSeed,
        uint256 kindSeed,
        uint256 tSeed,
        uint256 priceSeed,
        uint8 flags
    ) public {
        _prior(seed, n);

        uint256 mode = tSeed % 3;
        uint256 t;
        if (mode == 0) t = bound(tSeed / 3, 1, start - 1);
        else if (mode == 1) t = bound(tSeed / 3, vm.getBlockTimestamp(), end);
        else t = bound(tSeed / 3, end + 1, end + 30 days);
        vm.warp(t);
        feed.set(int256(bound(priceSeed, 1e8, 1e12)), t);

        bool pausedFlag = flags & 1 != 0;
        bool unfundedFlag = flags & 2 != 0;
        if (pausedFlag) presale.pause();
        if (unfundedFlag) _drain();

        uint256 kind = kindSeed % 3;
        uint256 amount = _amountFor(kind, amountSeed);
        IPresale.Quote memory q = _quote(kind, amount);

        // expected priority, computed outside the contract
        if (pausedFlag) assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Paused));
        else if (t < start) assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.NotStarted));
        else if (t > end) assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ended));
        else if (unfundedFlag) assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.NotFunded));
        else assertTrue(q.status == IPresale.QuoteStatus.Ok || q.status == IPresale.QuoteStatus.SoldOut);

        if (q.status == IPresale.QuoteStatus.Ok) _assertBuyMatchesQuote(q, kind, amount);
        else _assertBuyRevertsFor(q, kind, amount);
    }

    /// @dev AmountTooSmall: with a huge phase 0 price and no limits, the amount buys zero tokens if and only if the
    ///      external calculation gives zero. `alice`'s purchase matches the quote.
    function testFuzz_amountTooSmallMatchesBuy(uint256 amountSeed, bool viaEther, uint256 priceSeed) public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = type(uint32).max; // maximum phase price: USD 4,294.967295 per token
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
        vm.warp(start);
        uint256 p18 = bound(priceSeed, 1e8, 1e12) * 1e10;
        feed.set(int256(p18 / 1e10), vm.getBlockTimestamp());

        uint256 amount = bound(amountSeed, 1, viaEther ? 1e4 : 9000);
        uint256 usd = viaEther ? amount * p18 / 1e18 : amount; // 18-decimal USDC: 1 wei = 1 wei of USD
        uint256 expTokens = usd * 1e6 / type(uint32).max;

        IPresale.Quote memory q = viaEther ? p.quoteEther(amount) : p.quoteStable(address(usdc), amount);
        assertEq(q.usdValue, usd);
        if (expTokens == 0) {
            assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.AmountTooSmall));
            assertEq(q.tokens, 0);
            vm.prank(alice);
            vm.expectRevert(IPresaleErrors.AmountTooSmall.selector);
            if (viaEther) p.buyWithEther{value: amount}(0);
            else p.buyWithStable(address(usdc), amount, 0);
        } else {
            assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ok));
            assertEq(q.tokens, expTokens);
            vm.prank(alice);
            if (viaEther) p.buyWithEther{value: amount}(q.tokens);
            else p.buyWithStable(address(usdc), amount, q.tokens);
            assertEq(p.purchased(alice), q.tokens);
        }
    }

    /* ---------------- 4: the views never revert and are read-only ---------------- */

    function _stateHash() internal view returns (bytes32 h) {
        bytes memory acc = abi.encode(
            presale.totalSold(),
            presale.totalClaimed(),
            presale.currentPhase(),
            presale.paused(),
            saleToken.balanceOf(address(presale)),
            usdt.balanceOf(receiver),
            receiver.balance
        );
        for (uint256 i; i < 3; i++) {
            IPresale.Phase memory ph = presale.getPhase(i);
            acc = abi.encodePacked(acc, ph.cap, ph.price, ph.endTime, ph.sold);
        }
        address[5] memory all = [alice, bob, actors[2], actors[3], eve];
        for (uint256 i; i < 5; i++) {
            acc = abi.encodePacked(acc, presale.usdContributed(all[i]), presale.purchased(all[i]));
        }
        h = keccak256(acc);
    }

    function testFuzz_viewsNeverRevertAndAreReadOnly(
        uint256 seed,
        uint256 n,
        uint256 tSeed,
        uint256 amountSeed,
        uint8 flags
    ) public {
        if (flags & 4 != 0) _fillAll();
        else _prior(seed, n);

        uint256 t = bound(tSeed, 1, end * 3); // before, during and after `endingTime`
        vm.warp(t);
        feed.set(int256(ETH_PRICE), t);
        if (flags & 1 != 0) presale.pause();
        if (flags & 2 != 0) _drain();

        uint256 amount = bound(amountSeed, 0, type(uint96).max);
        bytes32 hashBefore = _stateHash();
        vm.record();
        presale.saleStatus();
        presale.userInfo(eve);
        presale.userInfo(alice);
        presale.getPhase(0);
        presale.getPhase(1);
        presale.getPhase(2);
        presale.quoteStable(address(usdt), amount);
        presale.quoteStable(address(usdc), amount);
        presale.quoteEther(amount);
        (, bytes32[] memory writes) = vm.accesses(address(presale));
        assertEq(writes.length, 0, "a view wrote to storage");
        assertEq(hashBefore, _stateHash(), "a view changed the state");
    }

    /* ---------------- 5: properties of saleStatus, userInfo and quotes ---------------- */

    function testFuzz_statusUserInfoAndQuoteProperties(
        uint256 seed,
        uint256 n,
        uint256 tSeed,
        uint256 amountSeed,
        bool fillAll
    ) public {
        if (fillAll) _fillAll();
        else _prior(seed, n);
        uint256 t = bound(tSeed, 1, end * 2);
        vm.warp(t);
        feed.set(int256(ETH_PRICE), t);

        _assertStatusProperties(t);
        _assertUserInfoProperties();
        _assertQuoteProperties(bound(amountSeed, 0, type(uint96).max));
    }

    function _assertStatusProperties(uint256 t) internal view {
        IPresale.SaleStatus memory s = presale.saleStatus();
        uint256 sumSold;
        for (uint256 i; i < 3; i++) {
            sumSold += s.phases[i].sold;
            assertLe(s.phases[i].sold, s.phases[i].cap, "phase cap exceeded");
        }
        assertEq(sumSold, s.totalSold, "sum of sold != totalSold");
        assertEq(s.totalSold, presale.totalSold());
        assertLe(s.totalSold, presale.maxSellingAmount());

        uint256 stored = presale.currentPhase();
        assertGe(s.currentPhase, stored, "effective < stored");
        assertLe(s.currentPhase, presale.PHASES_COUNT(), "effective > PHASES_COUNT");
        // all phases between the stored and the effective one are closed; the effective one is open
        for (uint256 j = stored; j < s.currentPhase; j++) {
            assertTrue(s.phases[j].sold >= s.phases[j].cap || t >= s.phases[j].endTime, "skipped phase is open");
        }
        if (s.currentPhase < 3) {
            assertTrue(
                s.phases[s.currentPhase].sold < s.phases[s.currentPhase].cap && t < s.phases[s.currentPhase].endTime,
                "effective phase is closed"
            );
        }
    }

    function _assertUserInfoProperties() internal view {
        address[5] memory all = [alice, bob, actors[2], actors[3], eve];
        uint256 sumPurchased;
        for (uint256 i; i < 5; i++) {
            IPresale.UserInfo memory u = presale.userInfo(all[i]);
            assertEq(u.remainingUsd, MAX_WALLET - u.usdContributed, "remainingUsd");
            assertLe(u.usdContributed, MAX_WALLET);
            assertEq(u.purchased, presale.purchased(all[i]));
            assertEq(u.usdContributed, presale.usdContributed(all[i]));
            sumPurchased += u.purchased;
        }
        assertEq(sumPurchased, presale.totalSold(), "conservation: sum(purchased) != totalSold");
    }

    function _assertQuoteProperties(uint256 amount) internal view {
        uint256 effective = presale.saleStatus().currentPhase;
        for (uint256 kind; kind < 3; kind++) {
            IPresale.Quote memory q = _quote(kind, amount);
            uint256 sum;
            for (uint256 i; i < 3; i++) {
                sum += q.tokensPerPhase[i];
                IPresale.Phase memory ph = presale.getPhase(i);
                assertLe(q.tokensPerPhase[i], ph.cap - ph.sold, "quotes more than the phase cap");
            }
            assertEq(sum, q.tokens, "sum(tokensPerPhase) != tokens");
            if (kind == 0) assertEq(q.usdValue, amount * 1e12);
            if (kind == 1) assertEq(q.usdValue, amount);
            if (q.tokens > 0) {
                assertLt(q.finalPhase, 3);
                assertGe(q.finalPhase, effective, "finalPhase < effective phase");
            } else {
                assertEq(q.finalPhase, 0, "with no tokens, finalPhase must be 0");
            }
            if (q.status == IPresale.QuoteStatus.SoldOut || q.status == IPresale.QuoteStatus.AmountTooSmall) {
                assertEq(q.tokens, 0);
            }
        }
    }

    /// @dev The prior purchases really leave partial and crossed phases (the sequence is not empty).
    function test_priorSequenceBuildsPartialAndCrossedPhases() public {
        _prior(7, 40);
        assertGt(presale.totalSold(), 0, "no purchases");
        assertGt(presale.getPhase(1).sold, 0, "did not cross into phase 1");
        assertGt(presale.currentPhase(), 0);
    }
}
