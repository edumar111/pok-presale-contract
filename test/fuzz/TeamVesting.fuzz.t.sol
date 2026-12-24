// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TeamVesting} from "src/TeamVesting.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";

/// @notice Properties of the `TeamVesting` schedule: 365-day cliff, linear up to 1,095 days, 15M POK.
contract TeamVestingFuzzTest is Test {
    uint256 internal constant TEAM_AMOUNT = 15_000_000 ether;
    uint64 internal constant CLIFF = 365 days;
    uint64 internal constant DURATION = 1_095 days;
    uint64 internal constant MAX_START = 4_000_000_000;

    address internal beneficiary = makeAddr("beneficiary");
    address internal stranger = makeAddr("stranger");
    MockERC20 internal token;

    function setUp() public {
        token = new MockERC20("POK", "POK", 18);
    }

    function _deploy(uint64 start, uint256 amount) internal returns (TeamVesting v) {
        v = new TeamVesting(beneficiary, start);
        token.mint(address(v), amount);
    }

    function testFuzz_vestedAmountMatchesSchedule(uint64 start, uint64 t) public {
        start = uint64(bound(start, 0, MAX_START));
        t = uint64(bound(t, 0, uint256(start) + 2 * DURATION));
        TeamVesting v = _deploy(start, TEAM_AMOUNT);
        uint256 vested = v.vestedAmount(address(token), t);

        if (t < uint256(start) + CLIFF) {
            assertEq(vested, 0);
        } else if (t >= uint256(start) + DURATION) {
            assertEq(vested, TEAM_AMOUNT);
        } else {
            assertEq(vested, TEAM_AMOUNT * (t - start) / DURATION);
            assertLe(vested, TEAM_AMOUNT);
        }
    }

    function testFuzz_vestedAmountMonotonic(uint64 start, uint64 t1, uint64 t2) public {
        start = uint64(bound(start, 0, MAX_START));
        t1 = uint64(bound(t1, 0, uint256(start) + 2 * DURATION));
        t2 = uint64(bound(t2, t1, uint256(start) + 2 * DURATION));
        TeamVesting v = _deploy(start, TEAM_AMOUNT);
        assertLe(v.vestedAmount(address(token), t1), v.vestedAmount(address(token), t2));
    }

    /// @dev Several releases (some by a third party): `released` follows the schedule and the total is conserved.
    function testFuzz_releaseSequenceConservesTotal(uint64 start, uint256 count, uint256 seed) public {
        start = uint64(bound(start, 0, MAX_START));
        count = bound(count, 1, 5);
        TeamVesting v = _deploy(start, TEAM_AMOUNT);

        uint256 ts = start;
        for (uint256 i; i < count; ++i) {
            ts += bound(uint256(keccak256(abi.encode(seed, i))), 0, 500 days);
            vm.warp(ts);
            if (uint256(keccak256(abi.encode(seed, i, "caller"))) % 2 == 0) {
                vm.prank(stranger);
            }
            v.release(address(token));

            assertEq(v.released(address(token)), v.vestedAmount(address(token), uint64(block.timestamp)));
            assertEq(token.balanceOf(beneficiary), v.released(address(token)));
            assertEq(token.balanceOf(address(v)) + v.released(address(token)), TEAM_AMOUNT);
            assertEq(token.balanceOf(stranger), 0);
        }
    }

    /// @dev Arbitrary amount and deposits after the cliff: never releases more than received, and it all comes out.
    function testFuzz_extraDepositsNeverOverRelease(
        uint64 start,
        uint256 initial,
        uint256 extra1,
        uint256 extra2,
        uint256 seed
    ) public {
        start = uint64(bound(start, 0, MAX_START));
        initial = bound(initial, 0, TEAM_AMOUNT);
        extra1 = bound(extra1, 0, TEAM_AMOUNT);
        extra2 = bound(extra2, 0, TEAM_AMOUNT);
        TeamVesting v = _deploy(start, initial);
        uint256 received = initial;

        vm.warp(uint256(start) + CLIFF + bound(seed, 0, 300 days));
        v.release(address(token));
        assertLe(v.released(address(token)), received);

        token.mint(address(v), extra1);
        received += extra1;
        vm.warp(block.timestamp + bound(uint256(keccak256(abi.encode(seed, 1))), 0, 200 days));
        v.release(address(token));
        assertLe(v.released(address(token)), received);
        assertEq(token.balanceOf(beneficiary), v.released(address(token)));

        token.mint(address(v), extra2);
        received += extra2;
        v.release(address(token));
        assertLe(v.released(address(token)), received);

        vm.warp(uint256(start) + DURATION);
        v.release(address(token));
        assertEq(v.released(address(token)), received);
        assertEq(token.balanceOf(beneficiary), received);
        assertEq(token.balanceOf(address(v)), 0);
    }
}
