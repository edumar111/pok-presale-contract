// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {Presale} from "src/Presale.sol";

/// @notice Deterministic scenarios for the gas baseline. Each test sets up the state, executes
///         the call of interest and records its gas with `vm.snapshotGasLastFrame` (`snapshots/` file).
///         The assertions, outside the measured call, confirm that the scenario is what it claims to be.
contract GasBenchmarkTest is PresaleBase {
    string internal constant GROUP = "baseline";

    uint256 internal constant STABLE_BUY = 50e6; // 50 USDT
    uint256 internal constant STABLE_TOKENS = 5_000 ether; // 50 USD at USD 0.010
    uint256 internal constant ETH_BUY = 0.1 ether; // USD 200 at USD 2,000 per ETH
    uint256 internal constant ETH_TOKENS = 20_000 ether; // 200 USD at USD 0.010
    uint256 internal constant PARTIAL_CLAIM_DELAY = 30 days;
    uint256 internal constant CROSS_FIRST_BUY = 99_990e6; // leaves 10 USD free in phase 1 (cap of USD 100,000)
    uint256 internal constant CROSS_SECOND_BUY = 20e6; // 10 USD in phase 1 and 10 USD in phase 2

    /* ------------------------------- purchases -------------------------------- */

    function test_gasBuyWithStableFirst() public {
        vm.warp(start);
        vm.prank(alice);
        presale.buyWithStable(address(usdt), STABLE_BUY, 0);
        vm.snapshotGasLastFrame(GROUP, "buyWithStable_first");

        assertEq(presale.purchased(alice), STABLE_TOKENS);
    }

    /// @dev Additional scenario: alice's first purchase with the phase already started (bob bought before),
    ///      so that the cost of the first write to `sold` is not attributed to storage packing.
    function test_gasBuyWithStableFirstPhaseStarted() public {
        vm.warp(start);
        _buyUsdt(bob, STABLE_BUY);
        vm.prank(alice);
        presale.buyWithStable(address(usdt), STABLE_BUY, 0);
        vm.snapshotGasLastFrame(GROUP, "buyWithStable_firstPhaseStarted");

        assertEq(presale.purchased(alice), STABLE_TOKENS);
        assertEq(presale.getPhase(0).sold, 2 * STABLE_TOKENS);
    }

    function test_gasBuyWithStableSubsequent() public {
        vm.warp(start);
        _buyUsdt(alice, STABLE_BUY);
        vm.prank(alice);
        presale.buyWithStable(address(usdt), STABLE_BUY, 0);
        vm.snapshotGasLastFrame(GROUP, "buyWithStable_subsequent");

        assertEq(presale.purchased(alice), 2 * STABLE_TOKENS);
    }

    function test_gasBuyWithStableCrossesPhase() public {
        vm.warp(start);
        Presale open = _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
        saleToken.mint(address(open), MAX);
        vm.prank(bob);
        usdt.approve(address(open), type(uint256).max);
        vm.prank(bob);
        open.buyWithStable(address(usdt), CROSS_FIRST_BUY, 0);
        assertLt(open.getPhase(0).sold, PHASE_CAP);
        assertEq(open.getPhase(1).sold, 0);

        vm.prank(bob);
        open.buyWithStable(address(usdt), CROSS_SECOND_BUY, 0);
        vm.snapshotGasLastFrame(GROUP, "buyWithStable_crossesPhase");

        assertEq(open.getPhase(0).sold, PHASE_CAP);
        assertGt(open.getPhase(1).sold, 0);
    }

    function test_gasBuyWithEtherFirst() public {
        vm.warp(start);
        vm.prank(alice);
        presale.buyWithEther{value: ETH_BUY}(0);
        vm.snapshotGasLastFrame(GROUP, "buyWithEther_first");

        assertEq(presale.purchased(alice), ETH_TOKENS);
    }

    function test_gasBuyWithEtherSubsequent() public {
        vm.warp(start);
        vm.prank(alice);
        presale.buyWithEther{value: ETH_BUY}(0);
        vm.prank(alice);
        presale.buyWithEther{value: ETH_BUY}(0);
        vm.snapshotGasLastFrame(GROUP, "buyWithEther_subsequent");

        assertEq(presale.purchased(alice), 2 * ETH_TOKENS);
    }

    /* --------------------------------- claim ---------------------------------- */

    function test_gasClaimTge() public {
        uint256 tge = _buyAndGetTge();
        vm.warp(tge);
        vm.prank(alice);
        presale.claim();
        vm.snapshotGasLastFrame(GROUP, "claim_tge");

        assertGt(presale.claimed(alice), 0);
        assertLt(presale.claimed(alice), STABLE_TOKENS);
    }

    function test_gasClaimPartial() public {
        uint256 tge = _buyAndGetTge();
        vm.warp(tge);
        vm.prank(alice);
        presale.claim();
        uint256 afterTge = presale.claimed(alice);

        vm.warp(tge + PARTIAL_CLAIM_DELAY);
        vm.prank(alice);
        presale.claim();
        vm.snapshotGasLastFrame(GROUP, "claim_partial");

        assertGt(presale.claimed(alice), afterTge);
        assertLt(presale.claimed(alice), STABLE_TOKENS);
    }

    function test_gasClaimFinal() public {
        uint256 tge = _buyAndGetTge();
        vm.warp(tge);
        vm.prank(alice);
        presale.claim();

        vm.warp(_fullyVestedTime());
        vm.prank(alice);
        presale.claim();
        vm.snapshotGasLastFrame(GROUP, "claim_final");

        assertEq(presale.claimed(alice), STABLE_TOKENS);
        assertEq(saleToken.balanceOf(alice), STABLE_TOKENS);
    }

    /// @dev Alice's purchase; returns the automatic TGE timestamp (without `setClaimStart`).
    function _buyAndGetTge() internal returns (uint256) {
        vm.warp(start);
        _buyUsdt(alice, STABLE_BUY);
        return end + presale.MAX_CLAIM_START_DELAY();
    }
}
