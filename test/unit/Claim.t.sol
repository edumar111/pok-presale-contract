// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {stdStorage, StdStorage} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleClaim} from "src/interfaces/IPresaleClaim.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Claim with vesting and `setClaimStart`: 20% at TGE and the rest linear over 90 days.
contract ClaimTest is PresaleBase {
    using stdStorage for StdStorage;

    uint256 internal constant ALICE_TOKENS = 5000 ether; // 50 USDT at USD 0.010
    uint256 internal constant AT_TGE = 1000 ether; // 20%
    uint256 internal constant DELAY = 30 days;
    uint256 internal constant VESTING = 90 days;

    function setUp() public override {
        super.setUp();
        vm.warp(start);
        _buyUsdt(alice, 50e6);
    }

    function _autoTge() internal view returns (uint256) {
        return end + DELAY;
    }

    function _claim(address who) internal {
        vm.prank(who);
        presale.claim();
    }

    function _setPurchased(address who, uint256 amount) internal {
        stdstore.target(address(presale)).sig("purchased(address)").with_key(who).checked_write(amount);
    }

    /* ------------------------------- constants ------------------------------- */

    function test_constants() public view {
        assertEq(presale.TGE_BPS(), 2_000);
        assertEq(presale.VESTING_DURATION(), VESTING);
        assertEq(presale.MAX_CLAIM_START_DELAY(), DELAY);
        assertEq(presale.claimStart(), 0);
    }

    /* ----------------------------- automatic TGE ----------------------------- */

    function test_claimBeforeAutomaticTgeReverts() public {
        vm.warp(end + 1);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, _autoTge()));
        vm.prank(alice);
        presale.claim();

        vm.warp(_autoTge() - 1);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, _autoTge()));
        vm.prank(alice);
        presale.claim();
        assertEq(presale.claimable(alice), 0);
    }

    function test_automaticTgeClaimsTwentyPercent() public {
        vm.warp(_autoTge());
        assertEq(presale.claimable(alice), AT_TGE);

        vm.expectEmit(true, false, false, true);
        emit IPresaleClaim.TokensClaimed(alice, AT_TGE);
        _claim(alice);

        assertEq(saleToken.balanceOf(alice), AT_TGE);
        assertEq(presale.claimed(alice), AT_TGE);
        assertEq(presale.totalClaimed(), AT_TGE);
        assertEq(presale.purchased(alice), ALICE_TOKENS);
        assertEq(presale.claimable(alice), 0);
    }

    function test_saleStatusShowsAutomaticTge() public view {
        IPresale.SaleStatus memory st = presale.saleStatus();
        assertEq(st.claimStart, _autoTge());
        assertFalse(st.claimStartSet);
    }

    /* ----------------------------- setClaimStart ----------------------------- */

    function test_setClaimStartHappyPath() public {
        uint256 ts = end + 10 days;
        vm.expectEmit(false, false, false, true);
        emit IPresaleClaim.ClaimStartSet(ts);
        presale.setClaimStart(ts);

        assertEq(presale.claimStart(), ts);
        IPresale.SaleStatus memory st = presale.saleStatus();
        assertEq(st.claimStart, ts);
        assertTrue(st.claimStartSet);
    }

    function test_setClaimStartMovesTge() public {
        uint256 ts = end + 10 days;
        presale.setClaimStart(ts);

        vm.warp(ts - 1);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, ts));
        vm.prank(alice);
        presale.claim();

        vm.warp(ts);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), AT_TGE);
    }

    function test_setClaimStartTwiceReverts() public {
        uint256 ts = end + 10 days;
        presale.setClaimStart(ts);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartAlreadySet.selector, ts));
        presale.setClaimStart(end + 11 days);
    }

    function test_setClaimStartBeforeEndingTimeReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooEarly.selector, end - 1, end));
        presale.setClaimStart(end - 1);
    }

    function test_setClaimStartAtEndingTimeAccepted() public {
        presale.setClaimStart(end);
        assertEq(presale.claimStart(), end);
    }

    function test_setClaimStartInPastAfterEndReverts() public {
        vm.warp(end + 100);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooEarly.selector, end + 99, end + 100));
        presale.setClaimStart(end + 99);
    }

    function test_setClaimStartAtNowAfterEndAccepted() public {
        vm.warp(end + 100);
        presale.setClaimStart(end + 100);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), AT_TGE);
    }

    function test_setClaimStartAfterLimitReverts() public {
        uint256 latest = _autoTge();
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooLate.selector, latest + 1, latest));
        presale.setClaimStart(latest + 1);
    }

    function test_setClaimStartAtLimitAccepted() public {
        presale.setClaimStart(_autoTge());
        assertEq(presale.claimStart(), _autoTge());
    }

    function test_setClaimStartOnlyOwner() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        presale.setClaimStart(end + 1);
    }

    function test_setClaimStartAfterAutomaticTgeReverts() public {
        vm.warp(_autoTge() + 1);
        uint256 nowTs = block.timestamp;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooLate.selector, nowTs, _autoTge()));
        presale.setClaimStart(nowTs);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooEarly.selector, nowTs - 1, nowTs));
        presale.setClaimStart(nowTs - 1);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooEarly.selector, _autoTge(), nowTs));
        presale.setClaimStart(_autoTge()); // the edge is already in the past: not allowed
    }

    /* -------------------------------- vesting -------------------------------- */

    function test_vestingMilestones() public {
        uint256 tge = _autoTge();

        vm.warp(tge);
        assertEq(presale.claimable(alice), AT_TGE);

        vm.warp(tge + 45 days); // halfway: 20% + 80% * 50% = 60%
        assertEq(presale.claimable(alice), 3000 ether);

        vm.warp(tge + VESTING - 1);
        assertLt(presale.claimable(alice), ALICE_TOKENS);

        vm.warp(tge + VESTING);
        assertEq(presale.claimable(alice), ALICE_TOKENS);

        vm.warp(tge + 365 days);
        assertEq(presale.claimable(alice), ALICE_TOKENS);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
    }

    /// @dev Vesting milestones, with literal days: 20% at TGE, 60% at day 45 and 100% at day 90.
    function test_buyerScheduleTwentySixtyHundred() public {
        uint256 tge = _autoTge();

        vm.warp(tge);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), 1000 ether);

        vm.warp(tge + 45 days);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), 3000 ether);

        vm.warp(tge + 90 days - 1);
        assertLt(presale.claimed(alice) + presale.claimable(alice), 5000 ether);

        vm.warp(tge + 90 days);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), 5000 ether);
    }

    function test_halfwayClaimAmount() public {
        vm.warp(_autoTge() + 45 days);
        vm.expectEmit(true, false, false, true);
        emit IPresaleClaim.TokensClaimed(alice, 3000 ether);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), 3000 ether);
    }

    function test_partialClaimsSumToPurchased() public {
        uint256 tge = _autoTge();
        vm.warp(tge);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), AT_TGE);

        vm.warp(tge + 30 days); // 1000 + 4000 * 30/90
        _claim(alice);
        uint256 afterMonth = AT_TGE + (ALICE_TOKENS - AT_TGE) * 30 days / VESTING;
        assertEq(saleToken.balanceOf(alice), afterMonth);

        vm.warp(tge + 45 days);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), 3000 ether);

        vm.warp(tge + VESTING);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
        assertEq(presale.claimed(alice), presale.purchased(alice));
        assertEq(presale.totalClaimed(), ALICE_TOKENS);
    }

    function test_secondClaimSameBlockReverts() public {
        vm.warp(_autoTge());
        _claim(alice);
        vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
        vm.prank(alice);
        presale.claim();
    }

    function test_afterFullClaimNothingToClaim() public {
        vm.warp(_autoTge() + VESTING);
        _claim(alice);
        vm.warp(_autoTge() + 2 * VESTING);
        vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
        vm.prank(alice);
        presale.claim();
    }

    function test_walletWithoutPurchasesNothingToClaim() public {
        vm.warp(_autoTge() + VESTING);
        vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
        vm.prank(bob);
        presale.claim();
    }

    function test_oneWeiPurchase() public {
        _setPurchased(bob, 1);
        vm.warp(_autoTge());
        assertEq(presale.claimable(bob), 0);
        vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
        vm.prank(bob);
        presale.claim();

        vm.warp(_autoTge() + VESTING);
        _claim(bob);
        assertEq(saleToken.balanceOf(bob), 1);
    }

    function test_fourWeiPurchase() public {
        _setPurchased(bob, 4);
        vm.warp(_autoTge());
        vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
        vm.prank(bob);
        presale.claim();

        vm.warp(_autoTge() + VESTING);
        _claim(bob);
        assertEq(saleToken.balanceOf(bob), 4);
    }

    function test_fiveWeiPurchaseReleasesOneAtTge() public {
        _setPurchased(bob, 5);
        vm.warp(_autoTge());
        _claim(bob);
        assertEq(saleToken.balanceOf(bob), 1);
        vm.warp(_autoTge() + VESTING);
        _claim(bob);
        assertEq(saleToken.balanceOf(bob), 5);
    }

    /* -------------------- pause, blacklist and withdrawal -------------------- */

    function test_pauseAndBlacklistDoNotBlockClaim() public {
        presale.blackList(alice);
        presale.pause();
        vm.warp(_autoTge());
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), AT_TGE);
    }

    function test_withdrawUnsoldAfterPartialClaimsKeepsOwed() public {
        vm.warp(_autoTge());
        _claim(alice);
        presale.withdrawUnsold();

        assertEq(saleToken.balanceOf(owner), MAX - ALICE_TOKENS);
        assertEq(saleToken.balanceOf(address(presale)), ALICE_TOKENS - AT_TGE);

        vm.warp(_autoTge() + VESTING);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
        assertEq(saleToken.balanceOf(address(presale)), 0);
    }

    /* ------------------------------- userInfo -------------------------------- */

    function test_userInfoAcrossTime() public {
        IPresale.UserInfo memory u = presale.userInfo(alice);
        assertEq(u.purchased, ALICE_TOKENS);
        assertEq(u.claimed, 0);
        assertEq(u.claimable, 0);

        vm.warp(_autoTge());
        u = presale.userInfo(alice);
        assertEq(u.claimable, AT_TGE);

        _claim(alice);
        u = presale.userInfo(alice);
        assertEq(u.purchased, ALICE_TOKENS);
        assertEq(u.claimed, AT_TGE);
        assertEq(u.claimable, 0);

        vm.warp(_autoTge() + 45 days);
        u = presale.userInfo(alice);
        assertEq(u.claimed, AT_TGE);
        assertEq(u.claimable, 3000 ether - AT_TGE);

        vm.warp(_autoTge() + VESTING);
        _claim(alice);
        u = presale.userInfo(alice);
        assertEq(u.claimed, ALICE_TOKENS);
        assertEq(u.claimable, 0);
    }
}
