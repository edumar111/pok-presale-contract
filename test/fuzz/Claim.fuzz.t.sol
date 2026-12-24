// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";
import {VestingMath} from "src/libraries/VestingMath.sol";

/// @notice Claim with vesting over time and `setClaimStart` limits (I1, I6, I9 in `docs/DESIGN_DECISIONS.md`).
contract ClaimFuzzTest is PresaleBase {
    /// @dev After each claim `claimed == vested(t)` and never exceeds the purchase; the last, after vesting, equals it.
    function testFuzz_claimsFollowVesting(uint256 usd, uint256[3] memory dts) public {
        vm.warp(start);
        _buyUsdt(alice, bound(usd, 10e6, 5000e6));
        uint256 total = presale.purchased(alice);
        uint256 tge = end + presale.MAX_CLAIM_START_DELAY();

        uint256 t = tge;
        for (uint256 i; i < 3; i++) {
            t += bound(dts[i], 0, 50 days);
            vm.warp(t);
            uint256 expected = VestingMath.vested(total, presale.TGE_BPS(), t - tge, presale.VESTING_DURATION());
            if (expected == presale.claimed(alice)) continue;
            vm.prank(alice);
            presale.claim();
            assertEq(presale.claimed(alice), expected);
            assertLe(presale.claimed(alice), total);
            _assertWithinIdeal(total, t - tge, presale.claimed(alice));
            assertEq(saleToken.balanceOf(alice), expected);
        }

        vm.warp(tge + presale.VESTING_DURATION() + bound(dts[0], 0, 365 days));
        if (presale.claimed(alice) < total) {
            vm.prank(alice);
            presale.claim();
        }
        assertEq(presale.claimed(alice), total);
        assertEq(presale.totalClaimed(), total);
    }

    /// @dev Before the effective TGE `claimable == 0` and `claim` reverts (I4).
    function testFuzz_beforeTgeNothingClaimable(uint256 usd, uint256 t) public {
        vm.warp(start);
        _buyUsdt(alice, bound(usd, 10e6, 5000e6));
        uint256 tge = end + presale.MAX_CLAIM_START_DELAY();
        vm.warp(bound(t, start, tge - 1));
        assertEq(presale.claimable(alice), 0);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, tge));
        presale.claim();
    }

    /// @dev I9: `setClaimStart` succeeds iff `max(endingTime, now) <= ts <= endingTime + 30 days`.
    function testFuzz_setClaimStartBounds(uint256 nowTs, uint256 ts) public {
        nowTs = bound(nowTs, 1, end + 60 days);
        ts = bound(ts, 0, end + 60 days);
        vm.warp(nowTs);
        uint256 earliest = end > nowTs ? end : nowTs;
        uint256 latest = end + presale.MAX_CLAIM_START_DELAY();

        if (ts < earliest) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooEarly.selector, ts, earliest));
        } else if (ts > latest) {
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartTooLate.selector, ts, latest));
        }
        presale.setClaimStart(ts);
        if (ts >= earliest && ts <= latest) assertEq(presale.claimStart(), ts);
    }

    /// @dev Bound independent of `VestingMath`: `claimed` never exceeds the rational ideal
    ///      `total * (20% + 80% * elapsed / 90 days)` and stays within 2 wei of it; with `elapsed >= 90 days`
    ///      it is exactly `total`. Comparison by cross-multiplication.
    function _assertWithinIdeal(uint256 total, uint256 elapsed, uint256 claimedAmount) internal view {
        uint256 dur = 90 days; // docs/TOKENOMICS.md: literal, not the contract value
        if (elapsed >= dur) {
            assertEq(claimedAmount, total, "in the end exactly the purchased amount is claimed");
            return;
        }
        uint256 scaled = total * (2_000 * dur + 8_000 * elapsed); // ideal * 10_000 * dur
        assertLe(claimedAmount * 10_000 * dur, scaled, "claimed more than the ideal");
        assertGt((claimedAmount + 2) * 10_000 * dur, scaled, "claimed 2 wei or more below the ideal");
    }

    /* ------------------------- several users, several phases ------------------------ */

    address[3] internal users;

    /// @dev Three buyers with different purchases at different moments of the sale (crossing phases), TGE
    ///      automatic, fixed or equal to `endingTime`, and 1 to 5 claim rounds at increasing instants.
    ///      Checks I1, I2, I4, I5, I6 and that the presale balance always covers the amount owed.
    function testFuzz_multiUserClaimSequences(
        uint256[3] memory usds,
        uint256[3] memory buyDts,
        uint256 tgeMode,
        uint256 tgeOffset,
        uint256 rounds,
        uint256[5] memory dts
    ) public {
        _setUpUsers();
        _buyAll(usds, buyDts);

        uint256 tge = _chooseTge(tgeMode, tgeOffset);

        // I4: one second before the TGE nobody claims
        vm.warp(tge - 1);
        for (uint256 i; i < 3; i++) {
            assertEq(presale.claimable(users[i]), 0);
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, tge));
            vm.prank(users[i]);
            presale.claim();
        }

        rounds = bound(rounds, 1, 5);
        uint256 t = tge;
        for (uint256 r; r < rounds; r++) {
            t += bound(dts[r], 0, 50 days);
            vm.warp(t);
            for (uint256 i; i < 3; i++) {
                _tryClaim(users[i], t - tge);
            }
            _assertGlobal();
        }

        // I6: once vesting is over everyone claims exactly what they bought
        vm.warp(tge + presale.VESTING_DURATION() + bound(dts[0], 0, 365 days));
        for (uint256 i; i < 3; i++) {
            _tryClaim(users[i], block.timestamp - tge);
            assertEq(presale.claimed(users[i]), presale.purchased(users[i]));
            assertEq(saleToken.balanceOf(users[i]), presale.purchased(users[i]));
        }
        assertEq(presale.totalClaimed(), presale.totalSold());
        assertEq(saleToken.balanceOf(address(presale)), MAX - presale.totalSold());
    }

    function _setUpUsers() internal {
        users = [alice, bob, makeAddr("carol")];
        usdt.mint(users[2], 10_000_000e6);
        vm.prank(users[2]);
        usdt.approve(address(presale), type(uint256).max);
    }

    /// @dev The last phase of `PresaleBase` ends at `start + 3000`; afterwards the purchase reverts with `SoldOut`.
    uint256 internal constant LAST_PHASE_DURATION = 3000;

    function _buyAll(uint256[3] memory usds, uint256[3] memory buyDts) internal {
        uint256 t = start;
        for (uint256 i; i < 3; i++) {
            t += bound(buyDts[i], 0, (LAST_PHASE_DURATION - 1) / 3);
            vm.warp(t);
            _buyUsdt(users[i], bound(usds[i], 10e6, 5000e6));
        }
        assertEq(
            presale.purchased(users[0]) + presale.purchased(users[1]) + presale.purchased(users[2]), presale.totalSold()
        );
    }

    /// @dev 0: automatic TGE; 1: fixed within `[endingTime, endingTime + 30 days]`; 2: fixed at `endingTime`.
    function _chooseTge(uint256 mode, uint256 offset) internal returns (uint256 tge) {
        mode = bound(mode, 0, 2);
        tge = end + presale.MAX_CLAIM_START_DELAY();
        if (mode == 1) tge = end + bound(offset, 0, presale.MAX_CLAIM_START_DELAY());
        if (mode == 2) tge = end;
        if (mode != 0) {
            presale.setClaimStart(tge);
            assertEq(presale.saleStatus().claimStart, tge);
        }
    }

    function _tryClaim(address who, uint256 elapsed) internal {
        uint256 total = presale.purchased(who);
        uint256 before = presale.claimed(who);
        uint256 balBefore = saleToken.balanceOf(who);
        if (presale.claimable(who) == 0) {
            vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
            vm.prank(who);
            presale.claim();
        } else {
            vm.prank(who);
            presale.claim();
        }
        uint256 afterClaim = presale.claimed(who);
        assertGe(afterClaim, before);
        assertLe(afterClaim, total, "I1");
        assertEq(saleToken.balanceOf(who) - balBefore, afterClaim - before);
        _assertWithinIdeal(total, elapsed, afterClaim);
        assertEq(presale.claimable(who), 0);
    }

    function _assertGlobal() internal view {
        uint256 sumClaimed;
        uint256 sumPurchased;
        for (uint256 i; i < 3; i++) {
            sumClaimed += presale.claimed(users[i]);
            sumPurchased += presale.purchased(users[i]);
        }
        assertEq(sumClaimed, presale.totalClaimed(), "I2 claimed");
        assertEq(sumPurchased, presale.totalSold(), "I2 purchased");
        assertGe(saleToken.balanceOf(address(presale)), presale.totalSold() - presale.totalClaimed(), "I7");
    }

    /* --------------------------------- I5 at the TGE -------------------------------- */

    /// @dev I5: at the exact TGE, for any purchase, `claimable` is 20% rounded down and the claim
    ///      is exactly that (expected value computed without `VestingMath`).
    function testFuzz_exactTgeReleasesTwentyPercent(uint256 usd, uint256 fixTge) public {
        vm.warp(start);
        _buyUsdt(alice, bound(usd, 10e6, 5000e6));
        uint256 total = presale.purchased(alice);
        uint256 tge = end + presale.MAX_CLAIM_START_DELAY();
        if (fixTge % 2 == 1) {
            tge = end + (fixTge / 2) % (presale.MAX_CLAIM_START_DELAY() + 1);
            presale.setClaimStart(tge);
        }
        vm.warp(tge);
        uint256 expected = total / 5; // 20% rounded down
        assertEq(presale.claimable(alice), expected);
        assertEq(presale.userInfo(alice).claimable, expected);
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), expected);
        assertEq(presale.claimed(alice), expected);
    }

    /* ----------------------------------- I9 ----------------------------------- */

    /// @dev Full I9: `setClaimStart` succeeds iff `claimStart == 0` and
    ///      `max(endingTime, now) <= ts <= endingTime + 30 days`; if it fails nothing changes; once set, another
    ///      call always reverts with `ClaimStartAlreadySet`.
    function testFuzz_setClaimStartSucceedsIffConditions(uint256 nowTs, uint256 ts, bool preset, uint256 presetTs)
        public
    {
        uint256 latest = end + presale.MAX_CLAIM_START_DELAY();
        if (preset) {
            presetTs = bound(presetTs, end, latest);
            presale.setClaimStart(presetTs);
        }
        nowTs = bound(nowTs, start, end + 60 days);
        ts = bound(ts, 0, end + 60 days);
        vm.warp(nowTs);

        bool expected = !preset && ts >= (end > nowTs ? end : nowTs) && ts <= latest;
        uint256 before = presale.claimStart();
        try presale.setClaimStart(ts) {
            assertTrue(expected, "succeeded outside the conditions");
            assertEq(presale.claimStart(), ts);
            assertEq(presale.saleStatus().claimStart, ts);
            assertTrue(presale.saleStatus().claimStartSet);
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartAlreadySet.selector, ts));
            presale.setClaimStart(ts);
        } catch {
            assertFalse(expected, "reverted within the conditions");
            assertEq(presale.claimStart(), before, "a failure does not change the TGE");
        }
    }

    /* --------------------------- the views never revert --------------------------- */

    /// @dev `saleStatus` and `userInfo` never revert at any instant or with any purchase, and are consistent.
    function testFuzz_viewsNeverRevert(uint256 usd, uint256 t, uint256 tgeOffset, bool fixTge) public {
        vm.warp(start);
        _buyUsdt(alice, bound(usd, 10e6, 5000e6));
        if (fixTge) presale.setClaimStart(end + bound(tgeOffset, 0, presale.MAX_CLAIM_START_DELAY()));
        vm.warp(bound(t, 0, type(uint64).max));
        IPresale.SaleStatus memory st = presale.saleStatus();
        IPresale.UserInfo memory u = presale.userInfo(alice);
        assertEq(st.claimStartSet, fixTge);
        assertLe(u.claimed + u.claimable, u.purchased);
        assertEq(u.claimable, presale.claimable(alice));
        if (block.timestamp < st.claimStart) assertEq(u.claimable, 0);
    }
}
