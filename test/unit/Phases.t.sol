// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

contract PhasesTest is PresaleBase {
    function _deployMain() internal override returns (Presale) {
        return _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
    }

    function test_phaseAdvancesByCap() public {
        vm.warp(start);
        // fill phase 1: 10M tokens * USD 0.010 = USD 100,000
        _buyUsdt(alice, 100_000e6);
        assertEq(presale.currentPhase(), 0); // exactly full; advances on the next purchase
        vm.expectEmit(true, false, false, false);
        emit IPresale.PhaseChanged(1);
        _buyUsdt(bob, 15e6); // USD 15 / USD 0.015 = 1000 tokens
        assertEq(presale.currentPhase(), 1);
        assertEq(presale.purchased(bob), 1000 ether);
    }

    function test_purchaseCrossingPhaseIsSplit() public {
        vm.warp(start);
        // USD 115,000: 100,000 fill phase 1 (10M), 15,000 at USD 0.015 = 1,000,000 tokens
        _buyUsdt(alice, 115_000e6);
        assertEq(presale.purchased(alice), 11_000_000 ether);
        assertEq(presale.currentPhase(), 1);
        (,,, uint256 sold0) = presale.phases(0);
        (,,, uint256 sold1) = presale.phases(1);
        assertEq(sold0, PHASE_CAP);
        assertEq(sold1, 1_000_000 ether);
    }

    function test_phaseAdvancesByTime() public {
        vm.warp(start + 1000 - 1); // one second before expiry: still phase 1
        _buyUsdt(alice, 10e6);
        assertEq(presale.currentPhase(), 0);
        assertEq(presale.purchased(alice), 1000 ether);

        vm.warp(start + 1000); // phase 1 expired
        _buyUsdt(bob, 15e6); // USD 0.015/token -> 1000
        assertEq(presale.currentPhase(), 1);
        assertEq(presale.purchased(bob), 1000 ether);
    }

    function test_skipsSeveralExpiredPhases() public {
        vm.warp(start + 2000);
        _buyUsdt(alice, 20e6); // USD 0.020 -> 1000
        assertEq(presale.currentPhase(), 2);
        assertEq(presale.purchased(alice), 1000 ether);
    }

    function test_soldOutLastPhaseNoPanic() public {
        vm.warp(start + 2000);
        // phase 3: 10M * USD 0.020 = USD 200,000
        _buyUsdt(alice, 200_000e6);
        vm.prank(bob);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 1e6, 0);
    }

    function test_overbuyingBeyondCapReverts() public {
        vm.warp(start + 2000);
        // an amount just below the cap passes; one above it reverts
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 250_000e6, 0);
    }

    function test_overbuyingAtCapBoundary() public {
        vm.warp(start + 2000);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 200_000e6 + 1, 0); // 1 minimum USDT unit above the cap
        _buyUsdt(alice, 200_000e6 - 1); // just below: passes
        assertLt(presale.totalSold(), MAX);
    }

    function test_expiredLastPhaseIsSoldOut() public {
        vm.warp(start + 3000);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 1e6, 0);
    }

    function testFuzz_invariantsAfterBuys(uint256 a, uint256 b, uint256 t) public {
        t = bound(t, 0, 2999);
        vm.warp(start + t);
        a = bound(a, 1e6, 100_000e6);
        b = bound(b, 1e6, 100_000e6);
        _buyUsdt(alice, a);
        _buyUsdt(bob, b);

        assertEq(presale.purchased(alice) + presale.purchased(bob), presale.totalSold());
        assertLe(presale.totalSold(), MAX);
        uint256 sum;
        for (uint256 i; i < 3; i++) {
            (uint256 cap,,, uint256 sold) = presale.phases(i);
            assertLe(sold, cap);
            sum += sold;
        }
        assertEq(sum, presale.totalSold());
    }
}
