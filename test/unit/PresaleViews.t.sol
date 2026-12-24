// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {Presale} from "src/Presale.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Unit tests for the `Presale` views and quotes.
contract PresaleViewsTest is PresaleBase {
    /* -------------------------------- helpers --------------------------------- */

    /// @dev Funded presale with no effective limits, with `alice`'s approval.
    function _open() internal returns (Presale p) {
        p = _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
    }

    function _sold(Presale p) internal view returns (uint256[3] memory s) {
        for (uint256 i; i < 3; i++) {
            s[i] = p.getPhase(i).sold;
        }
    }

    /// @dev Compares a quote with the actual effect of a purchase already made.
    function _assertMatches(
        Presale p,
        IPresale.Quote memory q,
        uint256[3] memory soldBefore,
        uint256 totalBefore,
        uint256 userTokens
    ) internal view {
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(userTokens, q.tokens, "tokens");
        assertEq(p.totalSold() - totalBefore, q.tokens, "totalSold");
        uint256[3] memory soldAfter = _sold(p);
        uint256 sum;
        for (uint256 i; i < 3; i++) {
            assertEq(soldAfter[i] - soldBefore[i], q.tokensPerPhase[i], "perPhase");
            sum += q.tokensPerPhase[i];
        }
        assertEq(sum, q.tokens, "sum");
        assertEq(p.currentPhase(), q.finalPhase, "finalPhase");
    }

    function _buyStableAndCompare(Presale p, uint256 amount) internal {
        IPresale.Quote memory q = p.quoteStable(address(usdt), amount);
        uint256[3] memory soldBefore = _sold(p);
        uint256 totalBefore = p.totalSold();
        uint256 userBefore = p.purchased(alice);
        vm.prank(alice);
        p.buyWithStable(address(usdt), amount, q.tokens);
        _assertMatches(p, q, soldBefore, totalBefore, p.purchased(alice) - userBefore);
    }

    /* -------------------------------- getPhase --------------------------------- */

    function test_getPhaseReturnsPhaseData() public view {
        for (uint256 i; i < 3; i++) {
            IPresale.Phase memory ph = presale.getPhase(i);
            (uint256 cap, uint256 price, uint256 endTime, uint256 sold) = presale.phases(i);
            assertEq(ph.cap, cap);
            assertEq(ph.price, price);
            assertEq(ph.endTime, endTime);
            assertEq(ph.sold, sold);
        }
        assertEq(presale.getPhase(1).price, PRICE_2);
    }

    function test_getPhaseInvalidIndexReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidPhase.selector, 3));
        presale.getPhase(3);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidPhase.selector, type(uint256).max));
        presale.getPhase(type(uint256).max);
    }

    /* ---------------------------- quote == purchase ----------------------------- */

    function test_quoteStableMatchesBuyInOnePhase() public {
        vm.warp(start);
        IPresale.Quote memory q = presale.quoteStable(address(usdt), 100e6);
        assertEq(q.usdValue, 100e18);
        assertEq(q.tokens, 10_000 ether); // USD 100 / 0.010
        assertEq(q.tokensPerPhase[0], 10_000 ether);
        assertEq(q.tokensPerPhase[1], 0);
        assertEq(q.finalPhase, 0);
        _buyStableAndCompare(presale, 100e6);
    }

    function test_quoteStable18DecimalsMatchesBuy() public {
        vm.warp(start);
        IPresale.Quote memory q = presale.quoteStable(address(usdc), 100 ether);
        assertEq(q.usdValue, 100e18);
        assertEq(q.tokens, 10_000 ether);
        uint256[3] memory soldBefore = _sold(presale);
        vm.prank(alice);
        presale.buyWithStable(address(usdc), 100 ether, q.tokens);
        _assertMatches(presale, q, soldBefore, 0, presale.purchased(alice));
    }

    function test_quoteStableCrossingPhasesMatchesBuy() public {
        Presale p = _open();
        vm.warp(start);
        // leaves 1,000 tokens (USD 10) in phase 0
        _buyStableAndCompare(p, 99_990e6);
        IPresale.Quote memory q = p.quoteStable(address(usdt), 20e6);
        assertEq(q.tokensPerPhase[0], 1000 ether);
        assertEq(q.tokensPerPhase[1], 666_666_666_666_666_666_666); // USD 10 / 0.015 rounded down
        assertEq(q.tokensPerPhase[2], 0);
        assertEq(q.tokens, q.tokensPerPhase[0] + q.tokensPerPhase[1]);
        assertEq(q.finalPhase, 1);

        uint256[3] memory soldBefore = _sold(p);
        uint256 totalBefore = p.totalSold();
        uint256 userBefore = p.purchased(alice);
        vm.expectEmit(true, false, false, false, address(p));
        emit IPresale.PhaseChanged(1);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 20e6, q.tokens);
        _assertMatches(p, q, soldBefore, totalBefore, p.purchased(alice) - userBefore);
    }

    function test_quoteStableExactPhaseRemainderStaysInPhase() public {
        Presale p = _open();
        vm.warp(start);
        _buyStableAndCompare(p, 99_990e6);
        // USD 10 buys exactly the 1,000 tokens left: no crossing
        IPresale.Quote memory q = p.quoteStable(address(usdt), 10e6);
        assertEq(q.tokens, 1000 ether);
        assertEq(q.finalPhase, 0);
        _buyStableAndCompare(p, 10e6);
    }

    function test_quoteStableSkipsExpiredPhase() public {
        Presale p = _open();
        vm.warp(start + 1000); // phase 0 expired by time
        IPresale.Quote memory q = p.quoteStable(address(usdt), 150e6);
        assertEq(q.tokensPerPhase[0], 0);
        assertEq(q.tokensPerPhase[1], 10_000 ether); // USD 150 / 0.015
        assertEq(q.finalPhase, 1);
        _buyStableAndCompare(p, 150e6);
        assertEq(p.currentPhase(), 1);
    }

    function test_quoteEtherMatchesBuyInOnePhase() public {
        vm.warp(start);
        IPresale.Quote memory q = presale.quoteEther(1 ether);
        assertEq(q.usdValue, 2000e18);
        assertEq(q.tokens, 200_000 ether); // USD 2000 / 0.010
        assertEq(q.finalPhase, 0);

        uint256[3] memory soldBefore = _sold(presale);
        vm.prank(alice);
        presale.buyWithEther{value: 1 ether}(q.tokens);
        _assertMatches(presale, q, soldBefore, 0, presale.purchased(alice));
    }

    function test_quoteEtherCrossingPhasesMatchesBuy() public {
        Presale p = _open();
        vm.warp(start);
        _buyStableAndCompare(p, 99_990e6);
        // 0.01 ETH = USD 20: crosses from phase 0 to 1
        IPresale.Quote memory q = p.quoteEther(0.01 ether);
        assertEq(q.usdValue, 20e18);
        assertEq(q.tokensPerPhase[0], 1000 ether);
        assertGt(q.tokensPerPhase[1], 0);
        assertEq(q.finalPhase, 1);

        uint256[3] memory soldBefore = _sold(p);
        uint256 totalBefore = p.totalSold();
        uint256 userBefore = p.purchased(alice);
        vm.prank(alice);
        p.buyWithEther{value: 0.01 ether}(q.tokens);
        _assertMatches(p, q, soldBefore, totalBefore, p.purchased(alice) - userBefore);
    }

    function test_quoteEtherTruncatesUsdDown() public {
        vm.warp(start);
        // 1 wei * 2000e18 / 1e18 = 2000 (truncates)
        assertEq(presale.quoteEther(1).usdValue, 2000);
        // 1e18 + 1 wei: the USD value changes no more than the exact product
        assertEq(presale.quoteEther(1 ether + 1).usdValue, 2000e18 + 2000);
    }

    /* ------------------------------- QuoteStatus -------------------------------- */

    function test_quoteStatusNotStartedPreviewsAllocation() public {
        // before the start: preview with tokens, and the purchase reverts with SaleNotStarted
        IPresale.Quote memory q = presale.quoteStable(address(usdt), 100e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.NotStarted));
        assertEq(q.tokens, 10_000 ether);
        assertEq(q.tokensPerPhase[0], 10_000 ether);

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleNotStarted.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_quoteStatusPaused() public {
        vm.warp(start);
        presale.pause();
        IPresale.Quote memory q = presale.quoteStable(address(usdt), 100e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Paused));
        assertEq(q.tokens, 10_000 ether);
        assertEq(uint8(presale.quoteEther(1 ether).status), uint8(IPresale.QuoteStatus.Paused));

        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_quoteStatusPausedBeforeNotStarted() public {
        // pause takes precedence over "not started" (same order as the purchase)
        presale.pause();
        assertEq(uint8(presale.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.Paused));
    }

    function test_quoteStatusEnded() public {
        vm.warp(end + 1);
        IPresale.Quote memory q = presale.quoteStable(address(usdt), 100e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.Ended));
        assertEq(q.tokens, 0);
        assertEq(q.finalPhase, 0);

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleEnded.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_quoteStatusAtEndingTimeThenEnded() public {
        // at `endingTime` a purchase is still valid, but the last phase has expired: no cap left
        vm.warp(end);
        assertEq(uint8(presale.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.SoldOut));
        // one second later, `Ended`
        vm.warp(end + 1);
        assertEq(uint8(presale.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.Ended));
    }

    function test_quoteStatusNotFunded() public {
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
        saleToken.mint(address(p), MAX - 1);
        vm.warp(start);
        IPresale.Quote memory q = p.quoteStable(address(usdt), 100e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.NotFunded));
        assertEq(q.tokens, 10_000 ether);

        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PresaleNotFunded.selector, MAX - 1, MAX));
        p.buyWithStable(address(usdt), 100e6, 0);

        // with the exact balance, the quote becomes Ok
        saleToken.mint(address(p), 1);
        assertEq(uint8(p.quoteStable(address(usdt), 100e6).status), uint8(IPresale.QuoteStatus.Ok));
    }

    function test_quoteStatusSoldOutAllPhasesExpired() public {
        vm.warp(start + 3000); // all three phases expired, sale not yet over
        IPresale.Quote memory q = presale.quoteStable(address(usdt), 100e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.SoldOut));
        assertEq(q.usdValue, 100e18);
        assertEq(q.tokens, 0);
        assertEq(q.tokensPerPhase[0] + q.tokensPerPhase[1] + q.tokensPerPhase[2], 0);
        assertEq(q.finalPhase, 0);

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_quoteStatusSoldOutWhenAmountExceedsRemaining() public {
        Presale p = _open();
        vm.warp(start + 2000); // only phase 2 remains (10M tokens at USD 0.020 = USD 200,000)
        // USD 200,001 does not fit: the allocation fails and the breakdown stays at zero
        IPresale.Quote memory q = p.quoteStable(address(usdt), 200_001e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.SoldOut));
        assertEq(q.tokens, 0);
        assertEq(q.tokensPerPhase[2], 0);

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 200_001e6, 0);

        // USD 200,000 fill the phase exactly and count as Ok
        IPresale.Quote memory ok = p.quoteStable(address(usdt), 200_000e6);
        assertEq(uint8(ok.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(ok.tokens, PHASE_CAP);
        assertEq(ok.finalPhase, 2);
    }

    function test_quoteStatusSoldOutAfterFillingEverything() public {
        Presale p = _open();
        vm.warp(start);
        vm.startPrank(alice);
        // fill all three phases: USD 100,000 + 150,000 + 200,000
        p.buyWithStable(address(usdt), 100_000e6, 0);
        p.buyWithStable(address(usdt), 150_000e6, 0);
        p.buyWithStable(address(usdt), 200_000e6, 0);
        vm.stopPrank();
        assertEq(p.totalSold(), MAX);

        IPresale.Quote memory q = p.quoteStable(address(usdt), 100e6);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.SoldOut));
        assertEq(q.tokens, 0);
        assertEq(uint8(p.quoteEther(1 ether).status), uint8(IPresale.QuoteStatus.SoldOut));

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_quoteStatusAmountTooSmall() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = type(uint32).max; // maximum phase price
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
        vm.warp(start);

        // 4,294 wei of USDC (4,294 wei of USD) -> 0 tokens (4,295 are needed)
        IPresale.Quote memory q = p.quoteStable(address(usdc), 4294);
        assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.AmountTooSmall));
        assertEq(q.tokens, 0);
        assertEq(q.usdValue, 4294);

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.AmountTooSmall.selector);
        p.buyWithStable(address(usdc), 4294, 0);

        // 4,295 wei of USDC -> exactly 1 token wei
        IPresale.Quote memory ok = p.quoteStable(address(usdc), 4295);
        assertEq(uint8(ok.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(ok.tokens, 1);
        // and zero is also AmountTooSmall
        assertEq(uint8(p.quoteStable(address(usdc), 0).status), uint8(IPresale.QuoteStatus.AmountTooSmall));
    }

    function test_quoteIgnoresWalletLimitsAndBlacklist() public {
        vm.warp(start);
        presale.blackList(alice);
        // above the per-wallet maximum (USD 5,000) and below the minimum (USD 10): the quote does not check them
        IPresale.Quote memory big = presale.quoteStable(address(usdt), 6000e6);
        assertEq(uint8(big.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(big.usdValue, 6000e18);
        IPresale.Quote memory small = presale.quoteStable(address(usdt), 1e6);
        assertEq(uint8(small.status), uint8(IPresale.QuoteStatus.Ok));
        assertEq(small.usdValue, 1e18);
    }

    /* ------------------------- reverts due to input or oracle ------------------------- */

    function test_quoteStableUnsupportedTokenReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UnsupportedPaymentToken.selector, address(0xdead)));
        presale.quoteStable(address(0xdead), 1e6);
    }

    function test_quoteEtherStaleOracleReverts() public {
        vm.warp(start);
        uint256 updatedAt = block.timestamp - 2 hours - 1;
        feed.set(int256(ETH_PRICE), updatedAt);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, updatedAt));
        presale.quoteEther(1 ether);

        // still valid at the exact age limit
        feed.set(int256(ETH_PRICE), block.timestamp - 2 hours);
        assertEq(presale.quoteEther(1 ether).usdValue, 2000e18);
    }

    function test_quoteEtherInvalidPriceReverts() public {
        feed.set(0, block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidOraclePrice.selector, int256(0)));
        presale.quoteEther(1 ether);
    }

    function test_quoteEtherStaleRoundReverts() public {
        feed.setRounds(5, 4);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOracleRound.selector, uint80(5), uint80(4)));
        presale.quoteEther(1 ether);
    }

    /* -------------------------------- saleStatus -------------------------------- */

    function test_saleStatusBeforeStart() public view {
        IPresale.SaleStatus memory s = presale.saleStatus();
        assertEq(s.currentPhase, 0);
        assertEq(s.totalSold, 0);
        assertEq(s.startingTime, start);
        assertEq(s.endingTime, end);
        assertFalse(s.paused);
        assertTrue(s.funded);
        assertEq(s.phases[0].cap, PHASE_CAP);
        assertEq(s.phases[1].price, PRICE_2);
        assertEq(s.phases[2].endTime, start + 3000);
        assertEq(s.phases[2].sold, 0);
    }

    function test_saleStatusPhaseExpiredByTimeAdvancesEffectivePhase() public {
        vm.warp(start + 999);
        assertEq(presale.saleStatus().currentPhase, 0);
        vm.warp(start + 1000);
        // phase 0 expires with no purchases: the stored getter stays at 0, the view already says 1
        assertEq(presale.saleStatus().currentPhase, 1);
        assertEq(presale.currentPhase(), 0);
        vm.warp(start + 2000);
        assertEq(presale.saleStatus().currentPhase, 2);
    }

    function test_saleStatusAllPhasesClosed() public {
        vm.warp(start + 3000);
        assertEq(presale.saleStatus().currentPhase, 3);
    }

    function test_saleStatusFullPhaseAdvancesEffectivePhaseAndReportsSold() public {
        Presale p = _open();
        vm.warp(start);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 100_000e6, 0);
        IPresale.SaleStatus memory s = p.saleStatus();
        assertEq(s.currentPhase, 1);
        assertEq(s.totalSold, PHASE_CAP);
        assertEq(s.phases[0].sold, PHASE_CAP);
        assertEq(s.phases[1].sold, 0);
        // the stored phase only advances on the next purchase
        assertEq(p.currentPhase(), 0);
    }

    function test_saleStatusPaused() public {
        vm.warp(start);
        presale.pause();
        assertTrue(presale.saleStatus().paused);
        presale.unpause();
        assertFalse(presale.saleStatus().paused);
    }

    function test_saleStatusNotFunded() public {
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
        assertFalse(p.saleStatus().funded);
        saleToken.mint(address(p), MAX - 1);
        assertFalse(p.saleStatus().funded);
        saleToken.mint(address(p), 1);
        assertTrue(p.saleStatus().funded);
    }

    function test_saleStatusAfterEndingTime() public {
        vm.warp(end + 1);
        IPresale.SaleStatus memory s = presale.saleStatus();
        assertEq(s.currentPhase, 3);
        assertFalse(s.paused);
        assertEq(s.endingTime, end);
    }

    /* --------------------------------- userInfo --------------------------------- */

    function test_userInfoWithoutPurchases() public view {
        IPresale.UserInfo memory u = presale.userInfo(alice);
        assertEq(u.purchased, 0);
        assertEq(u.usdContributed, 0);
        assertEq(u.remainingUsd, MAX_WALLET);
    }

    function test_userInfoAfterPurchase() public {
        vm.warp(start);
        _buyUsdt(alice, 100e6);
        IPresale.UserInfo memory u = presale.userInfo(alice);
        assertEq(u.purchased, 10_000 ether);
        assertEq(u.usdContributed, 100e18);
        assertEq(u.remainingUsd, MAX_WALLET - 100e18);
        // another wallet is not affected
        assertEq(presale.userInfo(bob).remainingUsd, MAX_WALLET);
    }

    function test_userInfoAtWalletCap() public {
        vm.warp(start);
        _buyUsdt(alice, 4_990e6);
        assertEq(presale.userInfo(alice).remainingUsd, 10e18);
        _buyUsdt(alice, 10e6);
        IPresale.UserInfo memory u = presale.userInfo(alice);
        assertEq(u.usdContributed, MAX_WALLET);
        assertEq(u.remainingUsd, 0);
    }

    function test_userInfoCountsDustInUsdContributed() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = type(uint32).max; // maximum phase price
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
        vm.warp(start);
        vm.prank(alice);
        p.buyWithStable(address(usdc), 5000, 0); // 1 token wei; the rest is dust
        IPresale.UserInfo memory u = p.userInfo(alice);
        assertEq(u.purchased, 1);
        assertEq(u.usdContributed, 5000);
    }

    /* ----------------------- views do not revert with the sale closed ----------------------- */

    function _callAllViews(Presale p) internal view {
        p.getPhase(0);
        p.saleStatus();
        p.userInfo(alice);
        p.quoteStable(address(usdt), 100e6);
        p.quoteEther(1 ether);
    }

    function test_viewsDoNotRevertWhenSaleEnded() public {
        vm.warp(end + 1);
        feed.set(int256(ETH_PRICE), block.timestamp);
        _callAllViews(presale);
    }

    function test_viewsDoNotRevertWhenSoldOut() public {
        Presale p = _open();
        vm.warp(start);
        vm.startPrank(alice);
        p.buyWithStable(address(usdt), 100_000e6, 0);
        p.buyWithStable(address(usdt), 150_000e6, 0);
        p.buyWithStable(address(usdt), 200_000e6, 0);
        vm.stopPrank();
        _callAllViews(p);
        assertEq(p.saleStatus().currentPhase, 3);
        assertEq(p.saleStatus().totalSold, MAX);
        assertEq(p.userInfo(alice).purchased, MAX);
    }

    function test_viewsDoNotRevertWhenPausedOrUnfunded() public {
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
        p.pause();
        _callAllViews(p);
    }

    function test_viewsDoNotChangeState() public {
        vm.warp(start);
        uint256 balanceBefore = saleToken.balanceOf(address(presale));
        _callAllViews(presale);
        assertEq(presale.totalSold(), 0);
        assertEq(presale.currentPhase(), 0);
        assertEq(saleToken.balanceOf(address(presale)), balanceBefore);
    }
}
