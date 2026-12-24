// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {stdStorage, StdStorage} from "forge-std/Test.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Covers the defense in depth of `_previewAllocation` (`totalSold + tokens > maxSellingAmount`).
/// @dev With the contract operating normally it is unreachable (each phase keeps `sold <= cap` and the caps add up to
///      `maxSellingAmount`), so a `totalSold` inconsistent with the phases is forced by writing its slot.
contract PresaleDefensiveSoldOutTest is PresaleBase {
    using stdStorage for StdStorage;

    function setUp() public override {
        super.setUp();
        vm.warp(start + 1);
        // totalSold is left 1 token below the maximum without any phase reflecting it
        stdstore.target(address(presale)).sig("totalSold()").checked_write(MAX - 1 ether);
    }

    function test_quoteIsSoldOutWhenTotalSoldWouldExceedMax() public view {
        IPresale.Quote memory q = presale.quoteStable(address(usdt), 100e6); // 10,000 tokens
        assertEq(uint256(q.status), uint256(IPresale.QuoteStatus.SoldOut));
        assertEq(q.tokens, 0);
        assertEq(q.tokensPerPhase[0], 0);
        assertEq(q.finalPhase, 0);
    }

    function test_RevertWhen_BuyWouldExceedMaxSellingAmountDespitePhaseRoom() public {
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }
}
