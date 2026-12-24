// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Per-wallet limits (10 to 5,000 USD) and slippage protection (`minTokensOut`).
contract PresaleLimitsTest is PresaleBase {
    // USD with 18 decimals and its USDT equivalent (6 decimals)
    uint256 internal constant USD_9_99 = 9.99e18;
    uint256 internal constant USD_10_01 = 10.01e18;
    uint256 internal constant USD_4999_99 = 4_999.99e18;
    uint256 internal constant USD_5000_01 = 5_000.01e18;

    function setUp() public override {
        super.setUp();
        vm.warp(start);
        feed.set(int256(ETH_PRICE), vm.getBlockTimestamp());
    }

    function _buy(address who, uint256 amountUsdt, uint256 minOut) internal {
        vm.prank(who);
        presale.buyWithStable(address(usdt), amountUsdt, minOut);
    }

    function _ethFor(uint256 usd18) internal pure returns (uint256) {
        // exact ETH for `usd18` at USD 2000 (exact multiple: no truncation)
        return usd18 * 1e18 / (ETH_PRICE * 1e10);
    }

    function _phaseSold(uint256 i) internal view returns (uint256 sold) {
        (,,, sold) = presale.phases(i);
    }

    /* --------------------------------- constructor --------------------------------- */

    function test_limitsStoredInConstructor() public view {
        assertEq(presale.minBuyUsd(), MIN_BUY);
        assertEq(presale.maxPerWalletUsd(), MAX_WALLET);
    }

    function test_constructorRejectsZeroMin() public {
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidBuyLimits.selector, 0, MAX_WALLET));
        new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(feed),
            MAX,
            start,
            end,
            IPresale.BuyLimits(0, MAX_WALLET),
            _phases()
        );
    }

    function test_constructorRejectsMaxBelowMin() public {
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidBuyLimits.selector, MIN_BUY, MIN_BUY - 1));
        new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(feed),
            MAX,
            start,
            end,
            IPresale.BuyLimits(MIN_BUY, MIN_BUY - 1),
            _phases()
        );
        // max == min is valid
        Presale p = new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(feed),
            MAX,
            start,
            end,
            IPresale.BuyLimits(MIN_BUY, MIN_BUY),
            _phases()
        );
        assertEq(p.maxPerWalletUsd(), MIN_BUY);
    }

    /* ---------------------------------- minimum ----------------------------------- */

    function test_minBuyUsdt() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, USD_9_99, MIN_BUY));
        presale.buyWithStable(address(usdt), 9_990_000, 0);

        _buy(alice, 10e6, 0); // at the limit
        _buy(bob, 10_010_000, 0); // above
        assertEq(presale.usdContributed(alice), MIN_BUY);
        assertEq(presale.usdContributed(bob), USD_10_01);
    }

    function test_minBuyUsdc18Decimals() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, USD_9_99, MIN_BUY));
        presale.buyWithStable(address(usdc), USD_9_99, 0);
        vm.prank(alice);
        presale.buyWithStable(address(usdc), MIN_BUY, 0);
        assertEq(presale.usdContributed(alice), MIN_BUY);
    }

    function test_minBuyEther() public {
        // 0.00499 ETH * 2000 = USD 9.98; 0.005 ETH = exactly USD 10; 0.005005 ETH = USD 10.01
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 9.98e18, MIN_BUY));
        presale.buyWithEther{value: 0.00499 ether}(0);

        // one wei below USD 10 reverts (the USD value truncates down)
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, MIN_BUY - 2000, MIN_BUY));
        presale.buyWithEther{value: 0.005 ether - 1}(0);

        vm.prank(alice);
        presale.buyWithEther{value: 0.005 ether}(0);
        vm.prank(bob);
        vm.deal(bob, 1 ether);
        presale.buyWithEther{value: 0.005005 ether}(0);
        assertEq(presale.usdContributed(alice), MIN_BUY);
        assertEq(presale.usdContributed(bob), USD_10_01);
    }

    /* ---------------------------------- maximum ----------------------------------- */

    function test_maxSinglePurchase() public {
        _buy(alice, 4_999_990_000, 0);
        assertEq(presale.usdContributed(alice), USD_4999_99);
        _buy(bob, 5_000e6, 0);
        assertEq(presale.usdContributed(bob), MAX_WALLET);

        address carol = makeAddr("carol");
        usdt.mint(carol, 10_000e6);
        vm.prank(carol);
        usdt.approve(address(presale), type(uint256).max);
        vm.prank(carol);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, USD_5000_01, MAX_WALLET));
        presale.buyWithStable(address(usdt), 5_000_010_000, 0);
    }

    function test_maxAccumulatedAcrossPurchases() public {
        _buy(alice, 2_500e6, 0);
        _buy(alice, 2_499_990_000, 0); // total 4,999.99
        assertEq(presale.usdContributed(alice), USD_4999_99);

        // 0.01 USD of headroom left; a valid purchase (>= minimum) exceeds it
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, 10e18, 0.01e18));
        presale.buyWithStable(address(usdt), 10e6, 0);

        // the exact split up to 5,000 with purchases of 2,500
        _buy(bob, 2_500e6, 0);
        _buy(bob, 2_500e6, 0);
        assertEq(presale.usdContributed(bob), MAX_WALLET);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, MIN_BUY, 0));
        presale.buyWithStable(address(usdt), 10e6, 0);
    }

    function test_maxBoundaryOnSecondPurchase() public {
        _buy(alice, 4_990e6, 0); // 10 USD left
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, 10.01e18, 10e18));
        presale.buyWithStable(address(usdt), 10_010_000, 0); // just above
        _buy(alice, 10e6, 0); // exactly at the limit
        assertEq(presale.usdContributed(alice), MAX_WALLET);
    }

    function test_maxAcrossPhaseBoundary() public {
        // The per-wallet maximum (5,000 USD) is far below the phase cap (USD 100,000): a deployment with
        // small phases is used to cross a phase within the limit.
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = 1_000_000 ether; // 1M tokens * USD 0.010 = USD 10,000
        ph[1].cap = 10_000_000 ether;
        ph[2].cap = 19_000_000 ether;
        Presale p = _deploy(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(bob);
        usdt.approve(address(p), type(uint256).max);

        // two wallets fill USD 9,995 of phase 1 (each one respects the maximum)
        address filler1 = makeAddr("filler1");
        address filler2 = makeAddr("filler2");
        usdt.mint(filler1, 5_000e6);
        usdt.mint(filler2, 5_000e6);
        vm.startPrank(filler1);
        usdt.approve(address(p), type(uint256).max);
        p.buyWithStable(address(usdt), 5_000e6, 0);
        vm.stopPrank();
        vm.startPrank(filler2);
        usdt.approve(address(p), type(uint256).max);
        p.buyWithStable(address(usdt), 4_995e6, 0);
        vm.stopPrank();
        // USD 5 left in phase 1 (500 tokens)

        // alice buys 4,999.99 in a single purchase that crosses a phase: passes
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 4_999_990_000, 0);
        assertEq(p.currentPhase(), 1);
        assertEq(p.usdContributed(alice), USD_4999_99);

        // bob tries 5,000.01 while crossing a phase: reverts on the total, not per phase
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, USD_5000_01, MAX_WALLET));
        p.buyWithStable(address(usdt), 5_000_010_000, 0);
        // exactly 5,000 crossing a phase passes
        vm.prank(bob);
        p.buyWithStable(address(usdt), 5_000e6, 0);
        assertEq(p.usdContributed(bob), MAX_WALLET);
    }

    function test_maxMixingStableAndEther() public {
        _buy(alice, 3_000e6, 0);
        // 1 ETH = USD 2000: total exactly 5,000
        vm.prank(alice);
        presale.buyWithEther{value: 1 ether}(0);
        assertEq(presale.usdContributed(alice), MAX_WALLET);

        // one more wei of ETH no longer fits (and is below the minimum, which is checked first)
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 2000, MIN_BUY));
        presale.buyWithEther{value: 1}(0);

        // ETH first and stablecoin after: 4,000 + 1,000.01 reverts; 4,000 + 1,000 passes
        vm.deal(bob, 10 ether);
        vm.prank(bob);
        presale.buyWithEther{value: 2 ether}(0);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, 1_000.01e18, 1_000e18));
        presale.buyWithStable(address(usdt), 1_000_010_000, 0);
        _buy(bob, 1_000e6, 0);
        assertEq(presale.usdContributed(bob), MAX_WALLET);
    }

    /* ----------------------------- counted USD and event ------------------------------ */

    function test_usdContributedCountsFullPaymentIncludingDust() public {
        // phase 1 price = 0.010: 10.005 USD -> 1,000 tokens + 0.005 USD of dust that buys no tokens
        vm.expectEmit(true, true, false, true);
        emit IPresale.TokenBuy(alice, address(usdt), 10_005_000, 10.005e18, 1000.5 ether, 0);
        _buy(alice, 10_005_000, 0);
        assertEq(presale.usdContributed(alice), 10.005e18);
        assertEq(presale.purchased(alice), 1000.5 ether);

        // real dust: price 3 (USD 0.000003) does not divide the USD exactly
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = 3_000_000; // USD 3 per token
        Presale p = _deploy(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(bob);
        usdt.approve(address(p), type(uint256).max);
        // USD 10 / USD 3 = 3.333... tokens: the remainder buys no tokens but is charged and counted in full
        vm.expectEmit(true, true, false, true);
        emit IPresale.TokenBuy(bob, address(usdt), 10e6, 10e18, 3_333_333_333_333_333_333, 0);
        vm.prank(bob);
        p.buyWithStable(address(usdt), 10e6, 0);
        assertEq(p.usdContributed(bob), 10e18);
        assertEq(p.purchased(bob), 3_333_333_333_333_333_333);
    }

    function test_usdContributedEtherTruncatesDown() public {
        // ETH = USD 2000.00000001 (8 decimals): msg.value * price / 1e18 truncates down
        feed.set(int256(ETH_PRICE) + 1, vm.getBlockTimestamp());
        uint256 value = 0.005 ether + 7;
        uint256 expectedUsd = value * (ETH_PRICE + 1) * 1e10 / 1e18;
        vm.expectEmit(true, true, false, true);
        emit IPresale.TokenBuy(alice, address(0), value, expectedUsd, expectedUsd * 1e6 / PRICE_1, 0);
        vm.prank(alice);
        presale.buyWithEther{value: value}(0);
        assertEq(presale.usdContributed(alice), expectedUsd);
        assertLe(expectedUsd * 1e18, value * (ETH_PRICE + 1) * 1e10); // never counts more than paid
    }

    /* ----------------------------------- slippage ----------------------------------- */

    function test_minTokensOutStable() public {
        // 50 USD at 0.010 = 5,000 tokens
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, 5000 ether, 5000 ether + 1)
        );
        presale.buyWithStable(address(usdt), 50e6, 5000 ether + 1);

        _buy(alice, 50e6, 5000 ether); // equal to the amount received
        assertEq(presale.purchased(alice), 5000 ether);
    }

    function test_minTokensOutEther() public {
        // 0.025 ETH = USD 50 -> 5,000 tokens
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, 5000 ether, 5000 ether + 1)
        );
        presale.buyWithEther{value: 0.025 ether}(5000 ether + 1);

        vm.prank(alice);
        presale.buyWithEther{value: 0.025 ether}(5000 ether);
        assertEq(presale.purchased(alice), 5000 ether);
    }

    function test_slippageOnPhaseChangeByCap() public {
        // alice quotes 100 USD in phase 1: 10,000 tokens. Phase 1 fills up before her purchase.
        uint256 quoted = 10_000 ether;
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = 1_000_000 ether;
        ph[1].cap = 10_000_000 ether;
        ph[2].cap = 19_000_000 ether;
        Presale p = _deploy(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
        vm.prank(bob);
        usdt.approve(address(p), type(uint256).max);
        usdt.mint(bob, 20_000e6);
        // two wallets fill phase 1 (USD 10,000), each respecting the maximum
        address other = makeAddr("other");
        usdt.mint(other, 5_000e6);
        vm.prank(other);
        usdt.approve(address(p), type(uint256).max);
        vm.prank(bob);
        p.buyWithStable(address(usdt), 5_000e6, 0);
        vm.prank(other);
        p.buyWithStable(address(usdt), 5_000e6, 0);
        (,,, uint256 sold0) = p.phases(0);
        assertEq(sold0, 1_000_000 ether);

        // now at 0.015: 100 USD = 6,666.66.. tokens < quoted
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, 6_666_666_666_666_666_666_666, quoted)
        );
        p.buyWithStable(address(usdt), 100e6, quoted);
        assertEq(p.usdContributed(alice), 0);
        assertEq(p.purchased(alice), 0);
    }

    function test_slippageOnPhaseChangeByTime() public {
        // quote at 0.010 in phase 1; the phase expires before the purchase
        uint256 quoted = 10_000 ether; // 100 USD
        vm.warp(start + 1000); // phase 1 expired: price 0.015
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, 6_666_666_666_666_666_666_666, quoted)
        );
        presale.buyWithStable(address(usdt), 100e6, quoted);
        assertEq(presale.currentPhase(), 0);
        assertEq(_phaseSold(1), 0);
    }

    function test_slippageOnEtherPriceChange() public {
        // alice quotes 0.05 ETH = USD 100 -> 10,000 tokens; the ETH price drops to 1,800 before the purchase
        uint256 quoted = 10_000 ether;
        feed.set(1800e8, vm.getBlockTimestamp());
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, 9_000 ether, quoted));
        presale.buyWithEther{value: 0.05 ether}(quoted);
        assertEq(presale.usdContributed(alice), 0);
        assertEq(receiver.balance, 0);

        // at the quoted price the same purchase passes
        feed.set(int256(ETH_PRICE), vm.getBlockTimestamp());
        vm.prank(alice);
        presale.buyWithEther{value: 0.05 ether}(quoted);
        assertEq(presale.purchased(alice), quoted);
    }

    /* ------------------------- state does not change on revert ------------------------- */

    function test_stateUnchangedAfterReverts() public {
        _buy(alice, 100e6, 0);
        uint256 usedBefore = presale.usdContributed(alice);
        uint256 balBefore = presale.purchased(alice);
        uint256 soldBefore = _phaseSold(0);
        uint256 totalBefore = presale.totalSold();
        uint256 usdtBefore = usdt.balanceOf(alice);

        // below the minimum
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, USD_9_99, MIN_BUY));
        presale.buyWithStable(address(usdt), 9_990_000, 0);
        // above the maximum
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, 5_000e18, 4_900e18));
        presale.buyWithStable(address(usdt), 5_000e6, 0);
        // slippage
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, 5000 ether, 5000 ether + 1)
        );
        presale.buyWithStable(address(usdt), 50e6, 5000 ether + 1);
        // slippage with ETH
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, 5000 ether, 5000 ether + 1)
        );
        presale.buyWithEther{value: 0.025 ether}(5000 ether + 1);

        assertEq(presale.usdContributed(alice), usedBefore);
        assertEq(presale.purchased(alice), balBefore);
        assertEq(_phaseSold(0), soldBefore);
        assertEq(presale.totalSold(), totalBefore);
        assertEq(usdt.balanceOf(alice), usdtBefore);
        assertEq(receiver.balance, 0);
    }
}
