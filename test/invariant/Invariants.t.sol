// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {InvariantsBase} from "test/invariant/InvariantsBase.t.sol";
import {
    PresaleHandler,
    STABLE_MAX_LIMITED,
    USDC_MAX_LIMITED,
    ETH_MAX_LIMITED
} from "test/invariant/handlers/PresaleHandler.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";

/// @notice Invariants with the real per-wallet limits (USD 10 to 5,000): purchases are small
///         and phases advance by time. Cap stress is in `InvariantsSoldOutTest`.
contract InvariantsTest is InvariantsBase {
    function _deployPresale(address token, address usdt_, address receiver_, IPresale.Phase[3] memory ph)
        internal
        override
        returns (Presale)
    {
        return _deploy(token, usdt_, receiver_, ph);
    }

    function _buyBounds() internal pure override returns (PresaleHandler.BuyBounds memory) {
        return PresaleHandler.BuyBounds(STABLE_MAX_LIMITED, USDC_MAX_LIMITED, ETH_MAX_LIMITED);
    }

    /// @dev Deterministic handler walk: successful purchases through all three means in all three phases, partial
    ///      claims during vesting and full ones after it ends. If the handler stopped reaching them,
    ///      this test fails.
    function test_handlerReachesAllPhasesAndVesting() public {
        handler.buy(0, 100e6);
        handler.buyUsdc(1, 100e18);
        handler.buyEth(2, 0.05 ether);
        assertEq(handler.ok("buy"), 1, "USDT purchase");
        assertEq(handler.ok("buyUsdc"), 1, "USDC purchase");
        assertEq(handler.ok("buyEth"), 1, "ETH purchase");
        assertTrue(handler.reachedPhase(0), "phase 1");
        handler.claim(0); // before the TGE: reverts
        assertEq(handler.ok("claim"), 0);

        handler.warpToPhase(1); // start of phase 2
        handler.buyEth(3, 0.05 ether);
        assertEq(handler.ok("buyEth"), 2, "ETH purchase phase 2");
        assertTrue(handler.reachedPhase(1), "phase 2");

        handler.warpToPhase(2); // start of phase 3
        handler.buy(0, 50e6);
        assertEq(handler.ok("buy"), 2, "USDT purchase phase 3");
        assertTrue(handler.reachedPhase(2), "phase 3");
        assertEq(handler.ghostMaxPhase(), 2);

        handler.warp(8 * 30 days); // dt % 8 == 0: jumps 30 days after the effective TGE
        handler.claim(0);
        handler.claim(1);
        assertEq(handler.ok("claim"), 2, "successful claims");
        assertEq(handler.claimsDuringVesting(), 2, "claims during vesting");
        for (uint256 i; i < 2; i++) {
            address a = actorList[i];
            assertGt(presale.claimed(a), 0, "partial claim: some");
            assertLt(presale.claimed(a), presale.purchased(a), "partial claim: not all");
        }

        handler.warp(8 * 100 days); // past the end of vesting
        handler.claim(0);
        handler.claim(1);
        handler.claim(2);
        handler.claim(3);
        assertGt(handler.claimsAfterVesting(), 0, "claims after vesting");

        // after vesting every actor that bought already has everything purchased
        for (uint256 i; i < actorList.length; i++) {
            assertEq(presale.claimed(actorList[i]), presale.purchased(actorList[i]));
        }
        assertGt(presale.totalSold(), 0);
        assertEq(handler.ghostTotalClaimed(), handler.ghostTotalPurchased());
    }
}
