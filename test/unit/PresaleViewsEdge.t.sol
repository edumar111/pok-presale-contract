// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Edge cases of the `Presale` quotes and views not covered by `PresaleViews.t.sol`:
///         exact cap, amounts 0 and 1 wei, exact seconds of `endTime` and `endingTime`, last phase exactly filled.
contract PresaleViewsEdgeTest is PresaleBase {
    /// @dev Funded presale with no effective limits (minimum 1 wei of USD).
    function _open(IPresale.Phase[3] memory ph) internal returns (Presale p) {
        p = _deployNoLimits(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
    }

    function _buy(Presale p, uint256 amount) internal {
        vm.prank(alice);
        p.buyWithStable(address(usdt), amount, 0);
    }

    /* ------------------------ quote that consumes exactly the cap ------------------------- */

    function test_quoteExactPhaseCapStaysInPhaseAndNextQuoteMovesOn() public {
        Presale p = _open(_phases());
        vm.warp(start);
        // USD 100,000 at USD 0.010 = 10M tokens = the whole phase 0 cap
        IPresale.Quote memory q = p.quoteStable(address(usdt), 100_000e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(q.tokens, PHASE_CAP);
        assertEq(q.tokensPerPhase[0], PHASE_CAP);
        assertEq(q.tokensPerPhase[1], 0);
        assertEq(q.finalPhase, 0, "an exact fill does not cross the phase in the quote");

        _buy(p, 100_000e6);
        assertEq(p.currentPhase(), 0, "the purchase does not advance the stored phase either");
        // the next quote already starts from phase 1
        IPresale.Quote memory next = p.quoteStable(address(usdt), 150e6);
        assertEq(next.tokensPerPhase[0], 0);
        assertEq(next.tokensPerPhase[1], 10_000 ether);
        assertEq(next.finalPhase, 1);
        assertEq(p.saleStatus().currentPhase, 1);
    }

    function test_quoteJustBelowAndJustAboveExactCap() public {
        Presale p = _open(_phases());
        vm.warp(start);
        // one wei USD below the exact cost: does not fill, stays in phase 0
        IPresale.Quote memory below = p.quoteStable(address(usdt), 99_999_999_999);
        assertEq(below.finalPhase, 0);
        assertLt(below.tokens, PHASE_CAP);
        // one USDT unit above (USD 100,000.000001): fills phase 0 and 1e12 wei USD move to phase 1
        IPresale.Quote memory above = p.quoteStable(address(usdt), 100_000_000_001);
        assertEq(above.tokensPerPhase[0], PHASE_CAP);
        assertEq(above.tokensPerPhase[1], 1e12 * 1e6 / PRICE_2); // 66,666,666 tokens (wei), rounded down
        assertEq(above.finalPhase, 1);
        assertEq(above.tokens, above.tokensPerPhase[0] + above.tokensPerPhase[1]);

        uint256 total0 = p.totalSold();
        vm.prank(alice);
        p.buyWithStable(address(usdt), 100_000_000_001, above.tokens);
        assertEq(p.totalSold() - total0, above.tokens);
        assertEq(p.currentPhase(), 1);
    }

    function test_quoteCrossingWithTinyPriceInFirstPhase() public {
        // phase 0 at USD 0.000003 per token: filling it costs USD 30 (3e19 wei USD)
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = 3;
        Presale p = _open(ph);
        vm.warp(start);
        IPresale.Quote memory exact = p.quoteStable(address(usdt), 30e6);
        assertEq(exact.tokensPerPhase[0], PHASE_CAP);
        assertEq(exact.finalPhase, 0);
        // one extra USDT unit (1e12 wei USD) moves to phase 1 at USD 0.015
        IPresale.Quote memory q = p.quoteStable(address(usdt), 30e6 + 1);
        assertEq(q.tokensPerPhase[0], PHASE_CAP);
        assertEq(q.tokensPerPhase[1], 1e12 * 1e6 / PRICE_2);
        assertEq(q.finalPhase, 1);
        assertEq(q.tokens, q.tokensPerPhase[0] + q.tokensPerPhase[1]);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 30e6 + 1, q.tokens);
        assertEq(p.purchased(alice), q.tokens);
    }

    /* ----------------------------- amounts 0 and 1 wei ----------------------------- */

    function test_quoteZeroAmount() public {
        vm.warp(start);
        IPresale.Quote memory s = presale.quoteStable(address(usdt), 0);
        assertEq(uint8(s.status), uint8(IPresale.QuoteStatus.AmountTooSmall));
        assertEq(s.usdValue, 0);
        assertEq(s.tokens, 0);
        assertEq(s.finalPhase, 0);
        IPresale.Quote memory e = presale.quoteEther(0);
        assertEq(uint8(e.status), uint8(IPresale.QuoteStatus.AmountTooSmall));
        assertEq(e.usdValue, 0);

        // a purchase with 0 reverts first on the minimum (with real limits and with a 1 wei USD minimum)
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 0, MIN_BUY));
        presale.buyWithStable(address(usdt), 0, 0);
        Presale p = _open(_phases());
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 0, 1));
        p.buyWithStable(address(usdt), 0, 0);
    }

    function test_quoteZeroAmountPausedReportsBlockerNotAmount() public {
        vm.warp(start);
        presale.pause();
        // the sale status takes precedence over AmountTooSmall
        assertEq(uint8(presale.quoteStable(address(usdt), 0).status), uint8(IPresale.QuoteStatus.Paused));
    }

    function test_quoteOneWeiOfEther() public {
        Presale p = _open(_phases());
        vm.warp(start);
        // 1 wei = USD 2000 wei -> 200,000 token wei at USD 0.010
        IPresale.Quote memory q = p.quoteEther(1);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(q.usdValue, 2000);
        assertEq(q.tokens, 200_000);
        vm.prank(alice);
        p.buyWithEther{value: 1}(q.tokens);
        assertEq(p.purchased(alice), 200_000);
        assertEq(p.userInfo(alice).usdContributed, 2000);
    }

    function test_quoteOneUnitOfStable() public {
        Presale p = _open(_phases());
        vm.warp(start);
        // 1 minimum USDT unit (6 decimals) = USD 0.000001 = 1e12 wei USD -> 1e14 token wei
        IPresale.Quote memory q = p.quoteStable(address(usdt), 1);
        assertEq(q.usdValue, 1e12);
        assertEq(q.tokens, 1e14);
        _buy(p, 1);
        assertEq(p.purchased(alice), 1e14);
        // with the real limits, 1 unit does not reach the minimum even though the quote is Ok
        assertEq(uint8(presale.quoteStable(address(usdt), 1).status), uint8(IPresale.QuoteStatus.Ok));
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 1e12, MIN_BUY));
        presale.buyWithStable(address(usdt), 1, 0);
    }

    function test_quoteOneWeiOfTokenWithMaxPrice() public {
        // maximum price (uint32, USD 4,294.967295): 4,295 wei USD (4,295 wei of USDC) buy exactly 1 token wei
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = type(uint32).max;
        Presale p = _open(ph);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
        vm.warp(start);
        IPresale.Quote memory q = p.quoteStable(address(usdc), 4295);
        assertEq(q.tokens, 1);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ok));
        vm.prank(alice);
        p.buyWithStable(address(usdc), 4295, 0);
        assertEq(p.purchased(alice), 1);
    }

    /* ------------------------ exact second of endTime and endingTime ------------------------- */

    function test_quoteAndBuyAtExactPhaseEndTime() public {
        Presale p = _open(_phases());
        // one second before phase 0 `endTime`: still open
        vm.warp(start + 999);
        IPresale.Quote memory before_ = p.quoteStable(address(usdt), 100e6);
        assertEq(before_.finalPhase, 0);
        assertEq(before_.tokensPerPhase[0], 10_000 ether);

        // at the exact `endTime` second the phase is closed (`>=`): quotes and buys in phase 1
        vm.warp(start + 1000);
        IPresale.Quote memory at = p.quoteStable(address(usdt), 150e6);
        assertEq(uint8(at.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(at.tokensPerPhase[0], 0);
        assertEq(at.tokensPerPhase[1], 10_000 ether);
        assertEq(at.finalPhase, 1);
        assertEq(p.saleStatus().currentPhase, 1);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 150e6, at.tokens);
        assertEq(p.getPhase(0).sold, 0);
        assertEq(p.getPhase(1).sold, 10_000 ether);
        assertEq(p.currentPhase(), 1);
    }

    function test_lastPhaseEndsAtEndingTimeIsSoldOutAtEndingTime() public {
        // the last phase expires exactly at `endingTime`
        IPresale.Phase[3] memory ph = _phases();
        ph[2].endTime = end;
        Presale p = _open(ph);

        vm.warp(end - 1);
        IPresale.Quote memory live = p.quoteStable(address(usdt), 100e6);
        assertEq(uint8(live.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(live.finalPhase, 2);
        assertEq(p.saleStatus().currentPhase, 2);

        // at `endingTime` the sale has not ended (`>`), but the last phase has: SoldOut, not Ended
        vm.warp(end);
        IPresale.Quote memory atEnd = p.quoteStable(address(usdt), 100e6);
        assertEq(uint8(atEnd.status), uint8(IPresale.QuoteStatus.SoldOut));
        assertEq(atEnd.tokens, 0);
        assertEq(p.saleStatus().currentPhase, 3);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 100e6, 0);

        vm.warp(end + 1);
        assertEq(uint8(p.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.Ended));
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleEnded.selector);
        p.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_quoteAtEndingTimeBuysInLastPhaseWhenPhaseOutlivesNothing() public {
        // the last phase of `_phases()` expires before `endingTime`; at `endingTime` there is no open phase although
        // the window is `Ok`: purchase and quote agree on SoldOut.
        vm.warp(end);
        assertEq(uint8(presale.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.SoldOut));
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_quoteAtExactStartingTime() public {
        vm.warp(start - 1);
        assertEq(uint8(presale.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.NotStarted));
        vm.warp(start);
        assertEq(uint8(presale.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.Ok));
    }

    /* ----------------------------- last phase exactly filled ----------------------------- */

    function test_quoteFillingLastPhaseExactlyThenSoldOut() public {
        Presale p = _open(_phases());
        vm.warp(start + 2000); // only phase 2 (10M tokens at USD 0.020 = USD 200,000)
        IPresale.Quote memory q = p.quoteStable(address(usdt), 200_000e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(q.tokens, PHASE_CAP);
        assertEq(q.tokensPerPhase[2], PHASE_CAP);
        assertEq(q.finalPhase, 2);

        _buy(p, 200_000e6);
        assertEq(p.getPhase(2).sold, PHASE_CAP);
        assertEq(p.currentPhase(), 2);

        // fills exactly: any later purchase is SoldOut and the effective phase is PHASES_COUNT
        IPresale.SaleStatus memory s = p.saleStatus();
        assertEq(s.currentPhase, 3);
        assertEq(s.phases[2].sold, s.phases[2].cap);
        IPresale.Quote memory after_ = p.quoteStable(address(usdt), 10e6);
        assertEq(uint8(after_.status), uint8(IPresale.QuoteStatus.SoldOut));
        assertEq(after_.tokens, 0);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 10e6, 0);
        // and the user view still responds
        assertEq(p.userInfo(alice).purchased, PHASE_CAP);
    }

    function test_quoteSellingEverythingInOnePurchase() public {
        Presale p = _open(_phases());
        vm.warp(start);
        // USD 100,000 + 150,000 + 200,000: exactly the three phases, in a single purchase
        IPresale.Quote memory q = p.quoteStable(address(usdt), 450_000e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(q.tokens, MAX);
        assertEq(q.tokensPerPhase[0], PHASE_CAP);
        assertEq(q.tokensPerPhase[1], PHASE_CAP);
        assertEq(q.tokensPerPhase[2], PHASE_CAP);
        assertEq(q.finalPhase, 2);

        vm.prank(alice);
        p.buyWithStable(address(usdt), 450_000e6, q.tokens);
        assertEq(p.totalSold(), MAX);
        assertEq(p.currentPhase(), 2);
        assertEq(p.saleStatus().currentPhase, 3);
        // one more USDT wei no longer fits
        assertEq(uint8(p.quoteStable(address(usdt), 1).status), uint8(IPresale.QuoteStatus.SoldOut));
    }

    function test_quoteExceedingTotalByOneUnitIsSoldOut() public {
        Presale p = _open(_phases());
        vm.warp(start);
        IPresale.Quote memory q = p.quoteStable(address(usdt), 450_001e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.SoldOut));
        assertEq(q.tokens, 0);
        assertEq(q.tokensPerPhase[0] + q.tokensPerPhase[1] + q.tokensPerPhase[2], 0);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 450_001e6, 0);
        assertEq(p.totalSold(), 0, "the rejected purchase left no state");
    }
}
