// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {console} from "forge-std/console.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {
    PresaleHandler,
    STABLE_MAX_LIMITED,
    USDC_MAX_LIMITED,
    ETH_MAX_LIMITED
} from "test/invariant/handlers/PresaleHandler.sol";

/// @notice Invariants of `Presale` with buyer and owner actions.
///         Minimal version; the `Invariants` suites extend it (ETH, USDC, oracle, phase).
contract PresaleAdminInvariantTest is StdInvariant, PresaleBase {
    PresaleHandler internal handler;
    address[] internal actorList;

    function setUp() public override {
        super.setUp();
        address carol = makeAddr("carol");
        usdt.mint(carol, 10_000_000e6);
        vm.prank(carol);
        usdt.approve(address(presale), type(uint256).max);
        actorList.push(alice);
        actorList.push(bob);
        actorList.push(carol);

        handler = new PresaleHandler(
            presale,
            saleToken,
            usdt,
            owner,
            actorList,
            PresaleHandler.BuyBounds(STABLE_MAX_LIMITED, USDC_MAX_LIMITED, ETH_MAX_LIMITED)
        );
        vm.warp(start);
        // initial purchases by each actor: this way every sequence has debt to claim and the calls to `claim`
        // that reach vesting do something useful (the handler keeps buying more during the sale)
        for (uint256 i; i < actorList.length; i++) {
            handler.buy(i, (i + 1) * 100e6);
        }
        targetContract(address(handler));
    }

    /// @dev What is owed to buyers is always backed by the presale balance.
    function invariant_balanceCoversOwed() public view {
        assertGe(saleToken.balanceOf(address(presale)), presale.totalSold() - presale.totalClaimed());
    }

    /// @dev I1 and I2: per user `claimed <= purchased`, the ghosts match the state and the sums
    ///      agree with the contract totals.
    function invariant_conservation() public view {
        uint256 sum;
        uint256 claimed;
        for (uint256 i; i < actorList.length; i++) {
            address a = actorList[i];
            sum += handler.ghostPurchased(a);
            claimed += handler.ghostClaimed(a);
            assertLe(handler.ghostClaimed(a), handler.ghostPurchased(a), "claimed > purchased");
            assertEq(presale.purchased(a), handler.ghostPurchased(a));
            assertEq(presale.claimed(a), handler.ghostClaimed(a));
            assertLe(presale.claimed(a), presale.purchased(a), "I1: claimed > purchased");
            assertEq(saleToken.balanceOf(a), handler.ghostClaimed(a));
        }
        assertEq(sum, presale.totalSold(), "I2: sum(purchased) != totalSold");
        assertEq(claimed, presale.totalClaimed(), "I2: sum(claimed) != totalClaimed");
        assertLe(presale.totalSold(), MAX);
    }

    /// @dev Nobody has claimed more than the rational vesting ideal (bound independent of `VestingMath`).
    function invariant_claimedNeverExceedsVestedIdeal() public view {
        uint256 tge = presale.saleStatus().claimStart;
        for (uint256 i; i < actorList.length; i++) {
            address a = actorList[i];
            uint256 c = presale.claimed(a);
            if (c == 0) continue;
            assertGe(block.timestamp, tge, "claim before the TGE");
            uint256 elapsed = block.timestamp - tge;
            uint256 dur = presale.VESTING_DURATION();
            if (elapsed >= dur) continue; // everything already vested: `claimed <= purchased` is enough
            // purchases after a claim only raise the ideal, so the bound with the final total holds
            assertLe(c * 10_000 * dur, presale.purchased(a) * (2_000 * dur + 8_000 * elapsed), "I: claimed > ideal");
        }
    }

    /// @dev I8: the effective TGE does not change once someone has claimed.
    function invariant_tgeFrozenAfterFirstClaim() public view {
        uint256 first = handler.ghostFirstClaimTge();
        if (first != 0) assertEq(presale.saleStatus().claimStart, first, "I8");
    }

    /// @dev The owner only withdraws the unsold amount and donations: never what is owed.
    function invariant_ownerNeverTakesOwed() public view {
        assertEq(saleToken.balanceOf(owner), handler.ghostOwnerWithdrawn());
        assertEq(
            saleToken.totalSupply(),
            saleToken.balanceOf(address(presale)) + _actorsBalance() + handler.ghostOwnerWithdrawn()
        );
    }

    function _actorsBalance() internal view returns (uint256 s) {
        for (uint256 i; i < actorList.length; i++) {
            s += saleToken.balanceOf(actorList[i]);
        }
    }

    function invariant_presaleHoldsNoStables() public view {
        assertEq(usdt.balanceOf(address(presale)), 0);
        assertEq(address(presale).balance, 0);
    }

    /// @dev Shown with -vv: how many useful calls there were versus reverts.
    function afterInvariant() public view {
        console.log("buy ok/revert", handler.ok("buy"), handler.reverted("buy"));
        console.log("claim ok/revert", handler.ok("claim"), handler.reverted("claim"));
        console.log("setClaimStart ok/revert", handler.ok("setClaimStart"), handler.reverted("setClaimStart"));
        console.log("claims fixedTge/autoTge", handler.claimsWithFixedTge(), handler.claimsWithAutoTge());
        console.log("withdrawUnsold ok/revert", handler.ok("withdrawUnsold"), handler.reverted("withdrawUnsold"));
        console.log("emergency ok/revert", handler.ok("emergency"), handler.reverted("emergency"));
        console.log("emergencySale ok/revert", handler.ok("emergencySale"), handler.reverted("emergencySale"));
        console.log("pause ok/noop", handler.ok("pause"), handler.reverted("pause"));
        console.log("donate ok", handler.ok("donate"));
    }
}
