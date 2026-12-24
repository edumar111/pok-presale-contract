// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";
import {ReentrantSaleToken, ReentrantBuyer} from "test/mocks/ReentrantSaleToken.sol";

/// @notice Claim edge cases with vesting: reentrancy, owner withdrawals, views and time edges.
///         Expected values are hand-calculated literals, not the `VestingMath` formula.
contract ClaimEdgeTest is PresaleBase {
    uint256 internal constant ALICE_TOKENS = 5000 ether; // 50 USDT at USD 0.010
    uint256 internal constant AT_TGE = 1000 ether;
    uint256 internal constant VESTING = 90 days;

    uint256 internal tge;

    function setUp() public override {
        super.setUp();
        vm.warp(start);
        _buyUsdt(alice, 50e6);
        tge = end + 30 days;
    }

    function _claim(address who) internal {
        vm.prank(who);
        presale.claim();
    }

    /* ------------------------------- reentrancy ------------------------------- */

    function test_claimIsNotReentrantThroughTokenHook() public {
        ReentrantSaleToken hostile = new ReentrantSaleToken();
        Presale p = _deploy(address(hostile), address(usdt), receiver, _phases());
        hostile.mint(address(p), MAX);

        ReentrantBuyer buyer = new ReentrantBuyer(address(p));
        usdt.mint(address(buyer), 50e6);
        vm.prank(address(buyer));
        usdt.approve(address(p), type(uint256).max);
        buyer.buy(address(usdt), 50e6);
        assertEq(p.purchased(address(buyer)), ALICE_TOKENS);

        vm.warp(tge);
        hostile.arm(address(p));
        buyer.claim();

        // the hook ran inside the transfer and the reentrant call was rejected
        assertEq(buyer.attempts(), 1);
        assertEq(buyer.reentrySucceeded(), 0);
        assertEq(bytes4(buyer.lastRevertData()), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        // and the 20% was delivered only once
        assertEq(hostile.balanceOf(address(buyer)), AT_TGE);
        assertEq(p.claimed(address(buyer)), AT_TGE);
        assertEq(p.totalClaimed(), AT_TGE);
    }

    /* --------------------------- owner withdrawals ---------------------------- */

    function test_claimsCompleteAfterWithdrawUnsoldBeforeAnyClaim() public {
        _buyUsdt(bob, 100e6); // 10,000 POK
        vm.warp(end + 1);
        presale.withdrawUnsold();
        uint256 owed = 15_000 ether;
        assertEq(saleToken.balanceOf(address(presale)), owed);
        assertEq(saleToken.balanceOf(owner), MAX - owed);

        vm.warp(tge);
        _claim(alice);
        _claim(bob);
        assertEq(saleToken.balanceOf(alice), AT_TGE);
        assertEq(saleToken.balanceOf(bob), 2000 ether);

        vm.warp(tge + VESTING);
        _claim(alice);
        _claim(bob);
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
        assertEq(saleToken.balanceOf(bob), 10_000 ether);
        assertEq(saleToken.balanceOf(address(presale)), 0);
    }

    function test_emergencyWithdrawNeverTouchesOwedDuringVesting() public {
        uint256[4] memory times = [tge - 1, tge, tge + 45 days, tge + VESTING];
        for (uint256 i; i < times.length; i++) {
            vm.warp(times[i]);
            vm.expectRevert(IPresaleErrors.SaleTokenNotWithdrawable.selector);
            presale.emergencyERC20Withdraw(address(saleToken), 1);
            uint256 all = saleToken.balanceOf(address(presale));
            vm.expectRevert(IPresaleErrors.SaleTokenNotWithdrawable.selector);
            presale.emergencyERC20Withdraw(address(saleToken), all);
        }
        // the amount owed remains intact and claimable
        assertEq(saleToken.balanceOf(address(presale)), MAX);
        _claim(alice);
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
    }

    function test_withdrawUnsoldDuringVestingNeverTakesOwed() public {
        uint256[3] memory times = [tge, tge + 45 days, tge + VESTING];
        for (uint256 i; i < times.length; i++) {
            vm.warp(times[i]);
            if (presale.claimable(alice) > 0) _claim(alice);
            uint256 owed = presale.totalSold() - presale.totalClaimed();
            if (saleToken.balanceOf(address(presale)) > owed) presale.withdrawUnsold();
            assertEq(saleToken.balanceOf(address(presale)), owed);
        }
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
        assertEq(saleToken.balanceOf(address(presale)), 0);
    }

    /* ------------------------------- time edges ------------------------------- */

    /// @dev Presale whose last phase lasts until `endingTime`, so that one can buy in the last second.
    function _deployLastSecond() internal returns (Presale p) {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].endTime = end - 2;
        ph[1].endTime = end - 1;
        ph[2].endTime = end;
        p = _deploy(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
        vm.warp(start);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 50e6, 0);
    }

    /// @dev With `claimStart == endingTime`, buy and claim never coincide in the same second: the last phase
    ///      expires with `block.timestamp >= endTime` and `endTime <= endingTime`, so at `endingTime` nothing is
    ///      sold anymore (`SoldOut`). Buying and claiming in the same second is unreachable.
    function test_noBuyAtEndingTimeEvenWithLastPhaseEndingThere() public {
        Presale p = _deployLastSecond();
        p.setClaimStart(end);
        vm.warp(end - 1);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 50e6, 0); // last second with sales
        // 5000 at the phase 1 price + 50 USDT at USD 0.020 (phase 3) = 2500
        assertEq(p.purchased(alice), 7500 ether);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, end));
        vm.prank(alice);
        p.claim();

        vm.warp(end);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 50e6, 0);

        assertEq(p.claimable(alice), 1500 ether);
        vm.prank(alice);
        p.claim();
        assertEq(saleToken.balanceOf(alice), 1500 ether);

        vm.warp(end + VESTING);
        vm.prank(alice);
        p.claim();
        assertEq(saleToken.balanceOf(alice), 7500 ether);
        assertEq(p.totalClaimed(), p.totalSold());
    }

    function test_vestingEdgeSecondsAroundEnd() public {
        vm.warp(tge + VESTING - 1);
        // 1000 + 4000 * (7,775,999 / 7,776,000) = 5000 - ceil(4000e18 / 7,776,000) = 5000e18 - 514,403,292,181,070 wei
        assertEq(presale.claimable(alice), 4_999_999_485_596_707_818_930);
        vm.warp(tge + VESTING);
        assertEq(presale.claimable(alice), ALICE_TOKENS);
    }

    /* -------------------------- views do not revert --------------------------- */

    function test_viewsNeverRevertAcrossTime() public {
        address[3] memory users = [alice, bob, makeAddr("nobody")];
        uint256[9] memory times =
            [uint256(0), 1, start - 1, end, end + 1, tge - 1, tge, tge + VESTING, uint256(type(uint64).max)];
        for (uint256 i; i < times.length; i++) {
            vm.warp(times[i]);
            IPresale.SaleStatus memory st = presale.saleStatus();
            assertEq(st.claimStart, tge);
            for (uint256 j; j < users.length; j++) {
                IPresale.UserInfo memory u = presale.userInfo(users[j]);
                assertLe(u.claimed, u.purchased);
                assertLe(u.claimable + u.claimed, u.purchased);
                assertEq(u.claimable, presale.claimable(users[j]));
            }
        }
    }

    function test_viewsNeverRevertWithClaimStartSet() public {
        presale.setClaimStart(end + 5 days);
        vm.warp(end + 5 days);
        IPresale.SaleStatus memory st = presale.saleStatus();
        assertTrue(st.claimStartSet);
        assertEq(st.claimStart, end + 5 days);
        _claim(alice);
        vm.warp(type(uint64).max);
        IPresale.UserInfo memory u = presale.userInfo(alice);
        assertEq(u.claimed, AT_TGE);
        assertEq(u.claimable, ALICE_TOKENS - AT_TGE);
    }

    /* ---------------------- several buyers, fixed values ---------------------- */

    function test_twoBuyersIndependentSchedules() public {
        _buyUsdt(bob, 100e6); // 10,000 POK
        vm.warp(tge + 30 days);
        _claim(alice);
        // 1000 + 4000 * 30/90 = 2333.333... -> 2333 ether + 333,333,333,333,333,333 wei
        assertEq(saleToken.balanceOf(alice), 2_333_333_333_333_333_333_333);
        assertEq(saleToken.balanceOf(bob), 0);

        _claim(bob);
        // 2000 + 8000 * 30/90 = 4666.666...
        assertEq(saleToken.balanceOf(bob), 4_666_666_666_666_666_666_666);

        vm.warp(tge + VESTING);
        _claim(alice);
        _claim(bob);
        assertEq(saleToken.balanceOf(alice), ALICE_TOKENS);
        assertEq(saleToken.balanceOf(bob), 10_000 ether);
        assertEq(presale.totalClaimed(), 15_000 ether);
        assertEq(presale.totalSold(), 15_000 ether);
    }
}
