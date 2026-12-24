// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Edge cases for limits and slippage: 1 wei differences, 18-decimal USDC, unusual ETH prices,
///         purchases crossing two phases and a deployment with `minBuyUsd == maxPerWalletUsd`.
contract PresaleLimitsEdgeTest is PresaleBase {
    function setUp() public override {
        super.setUp();
        vm.warp(start);
        feed.set(int256(ETH_PRICE), vm.getBlockTimestamp());
    }

    /// @dev Deployment with phases of 100 and 200 tokens (USD 1 and USD 3) to cross two phases in one purchase.
    function _tinyPhases() internal returns (Presale p) {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = 100 ether;
        ph[1].cap = 200 ether;
        ph[2].cap = MAX - 300 ether;
        p = _deploy(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.startPrank(alice);
        usdt.approve(address(p), type(uint256).max);
        usdc.approve(address(p), type(uint256).max);
        vm.stopPrank();
    }

    function test_maxUsdcOneWeiAroundLimit() public {
        vm.startPrank(alice);
        presale.buyWithStable(address(usdc), MAX_WALLET - 1, 0);
        // exactly 1 wei of USD left: below the minimum is checked before the maximum
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 1, MIN_BUY));
        presale.buyWithStable(address(usdc), 1, 0);
        vm.stopPrank();
        assertEq(presale.usdContributed(alice), MAX_WALLET - 1);

        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, MAX_WALLET + 1, MAX_WALLET));
        presale.buyWithStable(address(usdc), MAX_WALLET + 1, 0);
    }

    function test_minUsdcOneWeiBelow() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, MIN_BUY - 1, MIN_BUY));
        presale.buyWithStable(address(usdc), MIN_BUY - 1, 0);
        // 1 minimum USDT unit (6 dec) below 10 USD
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, MIN_BUY - 1e12, MIN_BUY));
        presale.buyWithStable(address(usdt), 10e6 - 1, 0);
    }

    function test_maxMixingUsdtAndUsdcExact() public {
        vm.startPrank(alice);
        presale.buyWithStable(address(usdt), 2_000e6, 0);
        presale.buyWithStable(address(usdc), 3_000 ether, 0);
        assertEq(presale.usdContributed(alice), MAX_WALLET);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, MIN_BUY, 0));
        presale.buyWithStable(address(usdt), 10e6, 0);
        vm.stopPrank();
    }

    function test_maxEtherOddPriceRounding() public {
        // ETH = USD 7: the smallest `value` above the maximum counts more than 5,000 USD; one wei less counts less
        feed.set(7e8, vm.getBlockTimestamp());
        uint256 price18 = 7e18;
        uint256 over = (MAX_WALLET * 1e18 + price18 - 1) / price18;
        uint256 overUsd = over * price18 / 1e18;
        uint256 underUsd = (over - 1) * price18 / 1e18;
        assertGt(overUsd, MAX_WALLET);
        assertLt(underUsd, MAX_WALLET);
        vm.deal(alice, over);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, overUsd, MAX_WALLET));
        presale.buyWithEther{value: over}(0);

        vm.prank(alice);
        presale.buyWithEther{value: over - 1}(0);
        assertEq(presale.usdContributed(alice), underUsd);
        // the remainder (< minimum) no longer allows buying
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 7, MIN_BUY));
        presale.buyWithEther{value: 1}(0);
    }

    function test_etherWeirdPriceNeverCountsMoreThanPaid() public {
        // price 1 (USD 1e-8 per ETH): 1e9 ETH do not fit; with 1,000 ETH the USD value is 1e-5 < minimum
        feed.set(1, vm.getBlockTimestamp());
        vm.deal(alice, 1000 ether);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 1000 ether * 1e10 / 1e18, MIN_BUY));
        presale.buyWithEther{value: 1000 ether}(0);
        assertEq(presale.usdContributed(alice), 0);
        assertEq(receiver.balance, 0);
    }

    function test_crossingTwoPhasesInOnePurchaseCountsFullUsd() public {
        Presale p = _tinyPhases();
        // phase 1: 100 tokens for USD 1; phase 2: 200 tokens for USD 3; the rest (USD 96) in phase 3 at 0.020
        uint256 expected = 100 ether + 200 ether + 4800 ether;
        vm.expectEmit(true, true, false, true);
        emit IPresale.PhaseChanged(2);
        vm.expectEmit(true, true, false, true);
        emit IPresale.TokenBuy(alice, address(usdt), 100e6, 100e18, expected, 2);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 100e6, expected);
        assertEq(p.purchased(alice), expected);
        assertEq(p.usdContributed(alice), 100e18);
        assertEq(p.currentPhase(), 2);
        (,,, uint256 s0) = p.phases(0);
        (,,, uint256 s1) = p.phases(1);
        (,,, uint256 s2) = p.phases(2);
        assertEq(s0, 100 ether);
        assertEq(s1, 200 ether);
        assertEq(s2, 4800 ether);
        assertEq(p.totalSold(), expected);
    }

    function test_slippageCrossingTwoPhases() public {
        Presale p = _tinyPhases();
        uint256 expected = 5100 ether;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, expected, expected + 1));
        p.buyWithStable(address(usdt), 100e6, expected + 1);
        assertEq(p.totalSold(), 0);
        assertEq(p.currentPhase(), 0);
        assertEq(p.usdContributed(alice), 0);
    }

    function test_crossingWithLimitBoundaryAcrossTwoPhases() public {
        Presale p = _tinyPhases();
        vm.startPrank(alice);
        p.buyWithStable(address(usdt), 4_990e6, 0); // crosses two phases; 10 USD left
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, 10e18 + 1e12, 10e18));
        p.buyWithStable(address(usdt), 10e6 + 1, 0);
        p.buyWithStable(address(usdt), 10e6, 0);
        vm.stopPrank();
        assertEq(p.usdContributed(alice), MAX_WALLET);
    }

    function test_minEqualsMaxDeployment() public {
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
        saleToken.mint(address(p), MAX);
        vm.startPrank(alice);
        usdt.approve(address(p), type(uint256).max);

        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, MIN_BUY - 1e12, MIN_BUY));
        p.buyWithStable(address(usdt), 10e6 - 1, 0);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, MIN_BUY + 1e12, MIN_BUY));
        p.buyWithStable(address(usdt), 10e6 + 1, 0);
        p.buyWithStable(address(usdt), 10e6, 0); // only possible purchase
        assertEq(p.usdContributed(alice), MIN_BUY);
        // with available = 0 < minimum, any purchase >= minimum exceeds the maximum
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, MIN_BUY, 0));
        p.buyWithStable(address(usdt), 10e6, 0);
        vm.stopPrank();
    }

    function test_availableBelowMinimumBlocksWallet() public {
        // 9.99 USD left (< minimum): no valid purchase fits, and the one that fits does not reach the minimum
        vm.startPrank(alice);
        presale.buyWithStable(address(usdt), 4_990_010_000, 0);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 9.99e18, MIN_BUY));
        presale.buyWithStable(address(usdt), 9_990_000, 0);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.WalletLimitExceeded.selector, MIN_BUY, 9.99e18));
        presale.buyWithStable(address(usdt), 10e6, 0);
        vm.stopPrank();
    }

    function test_usdContributedExactForSubCentAmounts() public {
        // 4,999.999999 USD (1 USDT unit below the maximum): counted exactly and tokens are floored
        _buyUsdt(alice, 4_999_999_999); // 4,999.999999 USD
        assertEq(presale.usdContributed(alice), 4_999_999_999e12);
        assertEq(presale.purchased(alice), 4_999_999_999e12 * 1e6 / PRICE_1);
    }

    function test_blacklistedAndLimitsOrder() public {
        // error order: blacklist before minimum
        presale.blackList(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UserBlacklisted.selector, alice));
        presale.buyWithStable(address(usdt), 1e6, 0);
    }
}
