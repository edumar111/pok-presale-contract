// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {VestingWallet} from "@openzeppelin/contracts/finance/VestingWallet.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {MockAirdrop} from "test/mocks/MockAirdrop.sol";

/// @notice Properties of the treasury (25M, linear 730 days) and the community reserve (10M, 180-day timelock).
contract CustodianVestingFuzzTest is Test {
    uint256 internal constant TREASURY_AMOUNT = 25_000_000 ether;
    uint256 internal constant RESERVE_AMOUNT = 10_000_000 ether;
    uint64 internal constant DURATION = 730 days;
    uint64 internal constant LOCK = 180 days;
    uint64 internal constant MAX_START = 4_000_000_000;

    address internal beneficiary = makeAddr("beneficiary");
    address internal eoa = makeAddr("eoa");
    MockERC20 internal token;

    function setUp() public {
        token = new MockERC20("POK", "POK", 18);
    }

    function _treasury(uint64 start) internal returns (VestingWallet v) {
        v = new VestingWallet(beneficiary, start, DURATION);
        token.mint(address(v), TREASURY_AMOUNT);
    }

    function _reserve(uint64 tge) internal returns (VestingWallet v) {
        v = new VestingWallet(eoa, tge + LOCK, 0);
        token.mint(address(v), RESERVE_AMOUNT);
    }

    // ------------------------------------------------------------ treasury

    function testFuzz_treasuryVestedMatchesSchedule(uint64 start, uint64 t) public {
        start = uint64(bound(start, 0, MAX_START));
        t = uint64(bound(t, 0, uint256(start) + 2 * DURATION));
        VestingWallet v = _treasury(start);
        uint256 vested = v.vestedAmount(address(token), t);

        if (t < start) {
            assertEq(vested, 0);
        } else if (t >= uint256(start) + DURATION) {
            assertEq(vested, TREASURY_AMOUNT);
        } else {
            assertEq(vested, TREASURY_AMOUNT * (t - start) / DURATION);
            assertLe(vested, TREASURY_AMOUNT);
        }
    }

    function testFuzz_treasuryVestedMonotonic(uint64 start, uint64 t1, uint64 t2) public {
        start = uint64(bound(start, 0, MAX_START));
        t1 = uint64(bound(t1, 0, uint256(start) + 2 * DURATION));
        t2 = uint64(bound(t2, t1, uint256(start) + 2 * DURATION));
        VestingWallet v = _treasury(start);
        assertLe(v.vestedAmount(address(token), t1), v.vestedAmount(address(token), t2));
    }

    function testFuzz_treasuryReleasesNeverExceed25MAndEndExact(uint64 start, uint64 a, uint64 b, uint64 c) public {
        start = uint64(bound(start, 0, MAX_START));
        VestingWallet v = _treasury(start);
        uint256 end = uint256(start) + DURATION;

        // Three random increasing instants before the end: the last payment is made by the `warp(end)`.
        a = uint64(bound(a, 0, end - 1));
        b = uint64(bound(b, a, end - 1));
        c = uint64(bound(c, b, end - 1));
        uint64[3] memory times = [a, b, c];

        uint256 previous;
        for (uint256 i = 0; i < times.length; i++) {
            vm.warp(times[i]);
            v.release(address(token));
            uint256 paid = token.balanceOf(beneficiary);
            assertLe(paid, TREASURY_AMOUNT);
            assertGe(paid, previous);
            assertEq(paid, v.released(address(token)));
            previous = paid;
        }
        assertLt(previous, TREASURY_AMOUNT);

        vm.warp(end);
        v.release(address(token));
        assertEq(token.balanceOf(beneficiary), TREASURY_AMOUNT);
        assertEq(token.balanceOf(address(v)), 0);
    }

    // -------------------------------------------------------------- reserve

    function testFuzz_reserveVestedIsAllOrNothing(uint64 tge, uint64 t) public {
        tge = uint64(bound(tge, 0, MAX_START));
        t = uint64(bound(t, 0, uint256(tge) + LOCK + 5 * 365 days));
        VestingWallet v = _reserve(tge);
        uint256 vested = v.vestedAmount(address(token), t);

        if (t < uint256(tge) + LOCK) {
            assertEq(vested, 0);
        } else {
            assertEq(vested, RESERVE_AMOUNT);
        }
    }

    function testFuzz_reserveAfterHandoverPaysNewOwnerOnly(uint64 tge, uint64 t, address caller) public {
        tge = uint64(bound(tge, 0, MAX_START));
        t = uint64(bound(t, uint256(tge) + LOCK, uint256(tge) + LOCK + 5 * 365 days));
        VestingWallet v = _reserve(tge);
        MockAirdrop airdrop = new MockAirdrop();

        vm.prank(eoa);
        v.transferOwnership(address(airdrop));

        vm.warp(t);
        vm.prank(caller);
        v.release(address(token));

        assertEq(token.balanceOf(address(airdrop)), RESERVE_AMOUNT);
        assertEq(token.balanceOf(eoa), 0);
        if (caller != address(airdrop)) assertEq(token.balanceOf(caller), 0);
        assertEq(token.balanceOf(address(v)), 0);
    }
}
