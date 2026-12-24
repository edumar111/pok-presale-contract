// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Administration properties of `Presale`: withdrawal of unsold tokens, emergency
///         withdrawal and pause, with arbitrary purchases and claims. Real limits (USD 10 to 5,000 per wallet).
contract PresaleAdminFuzzTest is PresaleBase {
    address internal carol = makeAddr("carol");
    address[3] internal actors;

    function setUp() public override {
        super.setUp();
        actors = [alice, bob, carol];
        usdt.mint(carol, 10_000_000e6);
        vm.prank(carol);
        usdt.approve(address(presale), type(uint256).max);
    }

    /// @dev Each actor buys an arbitrary amount within the limits; returns the amount sold.
    function _buyAll(uint256 a, uint256 b, uint256 c) internal returns (uint256 sold) {
        uint256[3] memory amts = [a, b, c];
        vm.warp(start);
        for (uint256 i; i < 3; i++) {
            _buyUsdt(actors[i], bound(amts[i], 10e6, 5000e6));
        }
        sold = presale.totalSold();
        assertGt(sold, 0);
    }

    /// @dev The actors flagged in `mask` claim.
    function _claimMasked(uint256 mask) internal {
        for (uint256 i; i < 3; i++) {
            if ((mask >> i) & 1 == 1) {
                vm.prank(actors[i]);
                presale.claim();
            }
        }
    }

    function testFuzz_withdrawUnsoldExactThenAllClaim(uint256 a, uint256 b, uint256 c, uint256 mask, uint256 t) public {
        uint256 sold = _buyAll(a, b, c);
        vm.warp(_fullyVestedTime() + bound(t, 0, 365 days));
        _claimMasked(mask);

        uint256 owed = presale.totalSold() - presale.totalClaimed();
        uint256 expected = saleToken.balanceOf(address(presale)) - owed;
        assertEq(expected, MAX - sold, "without donations the surplus is the unsold amount");

        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), expected, "withdraws exactly the surplus");
        assertEq(saleToken.balanceOf(address(presale)), owed, "exactly the amount owed remains");

        // everyone claims in full; whoever already claimed cannot repeat
        for (uint256 i; i < 3; i++) {
            uint256 pending = presale.purchased(actors[i]);
            if ((mask >> i) & 1 == 0) {
                vm.prank(actors[i]);
                presale.claim();
                assertEq(saleToken.balanceOf(actors[i]), pending);
            } else {
                vm.prank(actors[i]);
                vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
                presale.claim();
            }
        }
        assertEq(presale.totalClaimed(), sold);
        assertEq(saleToken.balanceOf(address(presale)), 0, "final balance 0 without donations");
        assertEq(saleToken.balanceOf(alice) + saleToken.balanceOf(bob) + saleToken.balanceOf(carol), sold);
    }

    function testFuzz_donationIsWithdrawableWithoutAffectingOwed(
        uint256 a,
        uint256 b,
        uint256 c,
        uint256 mask,
        uint256 donation
    ) public {
        donation = bound(donation, 1, 1e30);
        uint256 sold = _buyAll(a, b, c);
        saleToken.mint(address(presale), donation); // POK sent directly to the presale

        vm.warp(_fullyVestedTime());
        _claimMasked(mask);
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX - sold + donation, "unsold + donation");

        _claimMasked(~mask);
        assertEq(presale.totalClaimed(), sold);
        assertEq(saleToken.balanceOf(address(presale)), 0);
        assertEq(saleToken.balanceOf(alice) + saleToken.balanceOf(bob) + saleToken.balanceOf(carol), sold);
    }

    function testFuzz_withdrawUnsoldRevertsAtOrBeforeEnd(uint256 ts, uint256 buyAmount, bool buyFirst) public {
        if (buyFirst) {
            vm.warp(start);
            _buyUsdt(alice, bound(buyAmount, 10e6, 5000e6));
        }
        vm.warp(bound(ts, 1, end));
        vm.expectRevert(IPresaleErrors.SaleNotEnded.selector);
        presale.withdrawUnsold();
    }

    function testFuzz_withdrawUnsoldWorksAfterEnd(uint256 ts) public {
        vm.warp(bound(ts, end + 1, type(uint64).max));
        presale.withdrawUnsold();
        assertEq(saleToken.balanceOf(owner), MAX);
    }

    function testFuzz_emergencyWithdrawSaleTokenAlwaysReverts(uint256 amount, uint256 ts, uint256 buyAmount) public {
        if (bound(buyAmount, 0, 1) == 1) {
            vm.warp(start);
            _buyUsdt(alice, 50e6);
        }
        vm.warp(bound(ts, 1, type(uint64).max));
        vm.expectRevert(IPresaleErrors.SaleTokenNotWithdrawable.selector);
        presale.emergencyERC20Withdraw(address(saleToken), amount);
        assertEq(saleToken.balanceOf(address(presale)), MAX);
    }

    function testFuzz_pausedBuysAlwaysRevert(uint256 amount, uint256 ethAmount, uint256 ts, bool pauseBeforeStart)
        public
    {
        if (pauseBeforeStart) presale.pause();
        vm.warp(bound(ts, start, end));
        if (!pauseBeforeStart) presale.pause();

        vm.startPrank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithStable(address(usdt), amount, 0);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithStable(address(usdc), amount, 0);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        presale.buyWithEther{value: bound(ethAmount, 0, 1000 ether)}(0);
        vm.stopPrank();
        assertEq(presale.totalSold(), 0);
    }

    function testFuzz_claimAfterEndWorksWhilePaused(uint256 usdtAmount, uint256 t) public {
        usdtAmount = bound(usdtAmount, 10e6, 5000e6);
        vm.warp(start);
        _buyUsdt(alice, usdtAmount);
        uint256 owed = presale.purchased(alice);

        presale.pause();
        vm.warp(_fullyVestedTime() + bound(t, 0, 365 days));
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), owed);
        assertTrue(presale.paused());
    }
}
