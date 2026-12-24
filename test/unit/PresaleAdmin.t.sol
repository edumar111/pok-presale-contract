// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice `Presale` administration: purchase pause, unsold withdrawal, emergency withdrawal,
///         blacklist and permissions.
contract PresaleAdminTest is PresaleBase {
    uint256 internal constant ALICE_TOKENS = 5000 ether; // 50 USDT at USD 0.010
    uint256 internal constant BOB_TOKENS = 2000 ether; // 20 USDT at USD 0.010

    /* --------------------------------- pause --------------------------------- */

    function test_pauseBlocksBuysButNotClaim() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6);

        vm.expectEmit(false, false, false, true);
        emit Pausable.Paused(owner);
        presale.pause();
        assertTrue(presale.paused());

        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithStable(address(usdt), 50e6, 0);

        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithEther{value: 1 ether}(0);

        // claim works while paused
        vm.warp(_fullyVestedTime());
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
    }

    function test_unpauseResumesBuys() public {
        vm.warp(start);
        presale.pause();

        vm.expectEmit(false, false, false, true);
        emit Pausable.Unpaused(owner);
        presale.unpause();
        assertFalse(presale.paused());

        _buyUsdt(alice, 50e6);
        vm.prank(alice);
        presale.buyWithEther{value: 0.01 ether}(0); // USD 20
        assertEq(presale.purchased(alice), ALICE_TOKENS + 2000 ether);
    }

    function test_pauseTwiceReverts() public {
        presale.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.pause();
    }

    function test_unpauseWithoutPauseReverts() public {
        vm.expectRevert(Pausable.ExpectedPause.selector);
        presale.unpause();
    }

    /* ---------------------------- withdrawUnsold ----------------------------- */

    function test_withdrawUnsoldBeforeEndReverts() public {
        vm.expectRevert(IPresaleErrors.SaleNotEnded.selector);
        presale.withdrawUnsold();

        vm.warp(end); // not yet at the exact limit
        vm.expectRevert(IPresaleErrors.SaleNotEnded.selector);
        presale.withdrawUnsold();
    }

    function test_withdrawUnsoldAfterEndLeavesOwedForClaims() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6);
        _buyUsdt(bob, 20e6);

        vm.warp(_fullyVestedTime());
        uint256 unsold = MAX - ALICE_TOKENS - BOB_TOKENS;
        vm.expectEmit(true, false, false, true);
        emit IPresale.UnsoldWithdrawn(owner, unsold);
        presale.withdrawUnsold();

        assertEq(saleToken.balanceOf(owner), unsold);
        assertEq(saleToken.balanceOf(address(presale)), ALICE_TOKENS + BOB_TOKENS);

        vm.prank(alice);
        presale.claim();
        vm.prank(bob);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
        assertEq(saleToken.balanceOf(bob), BOB_TOKENS);
        assertEq(saleToken.balanceOf(address(presale)), 0);
    }

    function test_withdrawUnsoldAfterPartialClaims() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6);
        _buyUsdt(bob, 20e6);

        vm.warp(_fullyVestedTime());
        vm.prank(alice);
        presale.claim();

        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX - ALICE_TOKENS - BOB_TOKENS);
        assertEq(saleToken.balanceOf(address(presale)), BOB_TOKENS);

        vm.prank(bob);
        presale.claim();
        assertEq(saleToken.balanceOf(bob), BOB_TOKENS);
    }

    function test_withdrawUnsoldSecondCallReverts() public {
        vm.warp(end + 1);
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX);

        vm.expectRevert(IPresaleErrors.NothingToWithdraw.selector);
        presale.withdrawUnsold();
    }

    function test_withdrawUnsoldRecoversLaterDonation() public {
        vm.warp(end + 1);
        presale.withdrawUnsold();

        saleToken.mint(address(presale), 7 ether); // sent by mistake after the first withdrawal
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX + 7 ether);
    }

    function test_withdrawUnsoldAllSoldReverts() public {
        // presale without per-wallet limits, to sell the whole cap with a single address
        presale = _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
        saleToken.mint(address(presale), MAX);
        vm.prank(alice);
        usdt.approve(address(presale), type(uint256).max);
        usdt.mint(alice, 1_000_000_000e6);

        vm.warp(start);
        // phase 1: 10M * 0.010 = 100,000; phase 2: 150,000; phase 3: 200,000 (USDT, 6 decimals)
        vm.prank(alice);
        presale.buyWithStable(address(usdt), 100_000e6, 0);
        vm.warp(start + 1000);
        vm.prank(alice);
        presale.buyWithStable(address(usdt), 150_000e6, 0);
        vm.warp(start + 2000);
        vm.prank(alice);
        presale.buyWithStable(address(usdt), 200_000e6, 0);
        assertEq(presale.totalSold(), MAX);

        vm.warp(end + 1);
        vm.expectRevert(IPresaleErrors.NothingToWithdraw.selector);
        presale.withdrawUnsold();
    }

    function test_withdrawUnsoldBalanceBelowOwedReverts() public {
        // balance below the amount owed (unreachable in normal operation): 0 withdrawable, no panic
        vm.warp(start);
        _buyUsdt(alice, 50e6);
        vm.prank(address(presale));
        saleToken.transfer(address(1), MAX - ALICE_TOKENS + 1); // the balance ends at ALICE_TOKENS - 1

        vm.warp(end + 1);
        vm.expectRevert(IPresaleErrors.NothingToWithdraw.selector);
        presale.withdrawUnsold();
    }

    function test_withdrawUnsoldWorksWhilePaused() public {
        presale.pause();
        vm.warp(end + 1);
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX);
    }

    /* ------------------------ emergencyERC20Withdraw ------------------------- */

    function test_emergencyWithdrawSaleTokenReverts() public {
        vm.expectRevert(IPresaleErrors.SaleTokenNotWithdrawable.selector);
        presale.emergencyERC20Withdraw(address(saleToken), 1);

        vm.warp(end + 1);
        vm.expectRevert(IPresaleErrors.SaleTokenNotWithdrawable.selector);
        presale.emergencyERC20Withdraw(address(saleToken), 1);
    }

    function test_emergencyWithdrawOtherToken() public {
        usdt.mint(address(presale), 5e6);
        vm.expectEmit(true, false, false, true);
        emit IPresale.EmergencyWithdraw(address(usdt), 5e6);
        presale.emergencyERC20Withdraw(address(usdt), 5e6);
        assertEq(usdt.balanceOf(owner), 5e6);
    }

    /* ------------------------------- blacklist ------------------------------- */

    function test_blacklistedUserClaimsPurchasedTokens() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6);
        presale.blackList(alice);

        vm.warp(_fullyVestedTime());
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
    }

    function test_blacklistedUserCannotBuy() public {
        vm.warp(start);
        presale.blackList(alice);

        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UserBlacklisted.selector, alice));
        presale.buyWithStable(address(usdt), 50e6, 0);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UserBlacklisted.selector, alice));
        presale.buyWithEther{value: 1 ether}(0);
        vm.stopPrank();

        presale.removeBlacklist(alice);
        _buyUsdt(alice, 50e6);
        assertEq(presale.purchased(alice), ALICE_TOKENS);
    }

    function test_blacklistEvents() public {
        vm.expectEmit(true, false, false, true);
        emit IPresale.Blacklisted(alice, true);
        presale.blackList(alice);
        assertTrue(presale.isBlacklisted(alice));

        vm.expectEmit(true, false, false, true);
        emit IPresale.Blacklisted(alice, false);
        presale.removeBlacklist(alice);
        assertFalse(presale.isBlacklisted(alice));
    }

    /* ------------------------------ edge cases ------------------------------ */

    function test_pauseBeforeStartThenUnpauseAllowsBuyAtStart() public {
        presale.pause();
        vm.warp(start);
        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithStable(address(usdt), 50e6, 0);

        presale.unpause();
        _buyUsdt(alice, 50e6);
        assertEq(presale.purchased(alice), ALICE_TOKENS);
    }

    function test_pausedBuyRevertsWithPauseErrorBeforeBlacklistError() public {
        vm.warp(start);
        presale.blackList(alice);
        presale.pause();
        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithStable(address(usdt), 50e6, 0);
    }

    function test_blacklistedUserClaimsWhilePaused() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6);
        presale.blackList(alice);
        presale.pause();

        vm.warp(_fullyVestedTime());
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
    }

    function test_blacklistDoesNotAffectOthersOrWithdrawUnsold() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6);
        presale.blackList(alice);
        _buyUsdt(bob, 20e6); // bob keeps buying

        vm.warp(end + 1);
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX - ALICE_TOKENS - BOB_TOKENS);
    }

    function test_emergencyWithdrawOtherTokenWorksDuringSaleAndPause() public {
        presale.pause();
        usdc.mint(address(presale), 3 ether);
        presale.emergencyERC20Withdraw(address(usdc), 3 ether);
        assertEq(usdc.balanceOf(owner), 3 ether);
        assertEq(saleToken.balanceOf(address(presale)), MAX);
    }

    function test_withdrawUnsoldOnlyNewOwnerAfterTransfer() public {
        presale.transferOwnership(bob);
        vm.prank(bob);
        presale.acceptOwnership();

        vm.warp(end + 1);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, owner));
        presale.withdrawUnsold();

        vm.prank(bob);
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(bob), MAX);
    }

    function test_withdrawUnsoldOneSecondAfterEnd() public {
        vm.warp(end + 1);
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX);
    }

    /* ------------------------------ permissions ------------------------------ */

    function test_onlyOwnerFunctionsRejectThirdParty() public {
        bytes memory err = abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice);
        vm.startPrank(alice);

        vm.expectRevert(err);
        presale.pause();
        vm.expectRevert(err);
        presale.unpause();
        vm.expectRevert(err);
        presale.withdrawUnsold();
        vm.expectRevert(err);
        presale.emergencyERC20Withdraw(address(usdt), 1);
        vm.expectRevert(err);
        presale.blackList(bob);
        vm.expectRevert(err);
        presale.removeBlacklist(bob);
        vm.expectRevert(err);
        presale.transferOwnership(bob);

        vm.stopPrank();
    }
}
