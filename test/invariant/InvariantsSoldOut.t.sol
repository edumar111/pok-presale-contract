// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {InvariantsBase} from "test/invariant/InvariantsBase.t.sol";
import {
    PresaleHandler,
    STABLE_MAX_UNLIMITED,
    USDC_MAX_UNLIMITED,
    ETH_MAX_UNLIMITED
} from "test/invariant/handlers/PresaleHandler.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";

/// @notice The same seven invariants with the presale without per-wallet limit and purchases of up to a whole phase,
///         to stress the per-phase caps and `maxSellingAmount` (with the real limits only ~2M POK are sold).
///         Caps and prices are the usual ones (`PresaleBase._phases`).
contract InvariantsSoldOutTest is InvariantsBase {
    function _deployPresale(address token, address usdt_, address receiver_, IPresale.Phase[3] memory ph)
        internal
        override
        returns (Presale)
    {
        return _deployNoLimits(token, usdt_, receiver_, ph);
    }

    function _buyBounds() internal pure override returns (PresaleHandler.BuyBounds memory) {
        return PresaleHandler.BuyBounds(STABLE_MAX_UNLIMITED, USDC_MAX_UNLIMITED, ETH_MAX_UNLIMITED);
    }

    /// @dev Fills the three phases by cap (not by time) using only handler functions: USD 100,000, 150,000
    ///      and 200,000 buy exactly 10M POK at USD 0.010, 0.015 and 0.020. Then `maxSellingAmount` is exhausted.
    function test_handlerFillsAllPhasesByCapAndSoldOut() public {
        handler.buy(0, 100_000e6); // phase 1 via USDT
        assertEq(handler.ok("buy"), 1, "phase 1 purchase");
        assertTrue(handler.phaseFilledByCap(0), "phase 1 filled by cap");
        assertEq(presale.saleStatus().currentPhase, 1, "effective phase 2 without time passing");

        handler.buy(1, 150_000e6); // phase 2 via USDT
        assertEq(handler.ok("buy"), 2, "phase 2 purchase");
        assertTrue(handler.phaseFilledByCap(1), "phase 2 filled by cap");
        assertEq(presale.saleStatus().currentPhase, 2);
        assertFalse(handler.soldOut());

        handler.buyUsdc(2, 200_000e18); // phase 3 via USDC (18 decimals)
        assertEq(handler.ok("buyUsdc"), 1, "phase 3 purchase");
        assertTrue(handler.phaseFilledByCap(2), "phase 3 filled by cap");
        assertEq(handler.phasesFilledByCap(), 3);
        assertTrue(handler.soldOut(), "sold out");
        assertEq(presale.totalSold(), presale.maxSellingAmount());
        assertLt(block.timestamp, presale.getPhase(0).endTime, "all before phase 1 expired");

        // sold out: one more purchase reverts and changes nothing
        handler.buyEth(3, 1 ether);
        assertEq(handler.reverted("buyEth"), 1, "purchase after sold out");
        assertEq(presale.totalSold(), presale.maxSellingAmount());

        // at the end of vesting exactly what was purchased has been claimed
        handler.warp(8 * 100 days);
        for (uint256 i; i < actorList.length; i++) {
            handler.claim(i);
        }
        for (uint256 i; i < actorList.length; i++) {
            assertEq(presale.claimed(actorList[i]), presale.purchased(actorList[i]));
        }
        assertEq(handler.ghostTotalClaimed(), presale.maxSellingAmount());
    }
}
