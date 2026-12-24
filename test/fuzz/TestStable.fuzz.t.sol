// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TestStable} from "src/test-tokens/TestStable.sol";
import {ITestStable} from "src/interfaces/ITestStable.sol";

/// @title TestStableFuzzTest
/// @notice Faucet fuzz: cap per period, revert within the cooldown and turns independent of transfers.
contract TestStableFuzzTest is Test {
    uint256 internal constant AMOUNT = 5_000e6;
    uint256 internal constant COOLDOWN = 24 hours;
    uint256 internal constant ACTORS = 5;
    uint256 internal constant STEPS = 24;
    /// @dev One in every ZERO_SKIP_ONE_IN advances is 0, to repeat calls in the same block.
    uint256 internal constant ZERO_SKIP_ONE_IN = 4;
    uint256 internal constant ZERO_SKIP_SHIFT = 8;
    uint256 internal constant SKIP_SHIFT = 16;
    uint256 internal constant MAX_SKIP = 3 days;

    TestStable internal token;

    function setUp() public {
        token = new TestStable("POK Demo Test USDT", "tUSDT");
    }

    function _actor(uint256 i) internal pure returns (address) {
        return address(uint160(0xA000 + i));
    }

    /// @dev Random sequence of (address, time advance). Each attempt reverts if and only if it is within
    ///      the cooldown, and balances and supply match what was minted.
    function testFuzz_sequenceRespectsCapAndSupply(uint256 seed, uint256 start) public {
        start = bound(start, 0, type(uint64).max);
        vm.warp(start);
        uint256[ACTORS] memory drips;
        uint256[ACTORS] memory first;
        uint256 totalDrips;

        for (uint256 i; i < STEPS; ++i) {
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            uint256 who = h % ACTORS;
            // advances from 0 to ~3 days; often 0 or close to the limit
            uint256 dt = (h >> ZERO_SKIP_SHIFT) % ZERO_SKIP_ONE_IN == 0 ? 0 : bound(h >> SKIP_SHIFT, 0, MAX_SKIP);
            skip(dt);
            address a = _actor(who);
            uint256 next = token.nextFaucetTime(a);

            vm.prank(a);
            if (block.timestamp < next) {
                vm.expectRevert(abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, a, next));
                token.faucet();
            } else {
                token.faucet();
                if (drips[who] == 0) first[who] = block.timestamp;
                ++drips[who];
                ++totalDrips;
                assertEq(token.nextFaucetTime(a), block.timestamp + COOLDOWN);
            }

            // cap per period: at most elapsed / COOLDOWN + 1 handouts fit in [first, now]
            for (uint256 j; j < ACTORS; ++j) {
                if (drips[j] == 0) continue;
                assertEq(token.balanceOf(_actor(j)), drips[j] * AMOUNT);
                assertLe(token.balanceOf(_actor(j)), AMOUNT * ((block.timestamp - first[j]) / COOLDOWN + 1));
            }
            assertEq(token.totalSupply(), totalDrips * AMOUNT);
            assertEq(token.totalSupply() % AMOUNT, 0);
        }
    }

    function testFuzz_revertsAnywhereInsideCooldown(uint256 start, uint256 dt) public {
        start = bound(start, 0, type(uint64).max);
        dt = bound(dt, 0, COOLDOWN - 1);
        vm.warp(start);
        address a = _actor(0);
        vm.prank(a);
        token.faucet();

        vm.warp(start + dt);
        vm.prank(a);
        vm.expectRevert(abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, a, start + COOLDOWN));
        token.faucet();
        assertEq(token.balanceOf(a), AMOUNT);
    }

    function testFuzz_succeedsFromCooldownOnward(uint256 start, uint256 extra) public {
        start = bound(start, 0, type(uint64).max);
        extra = bound(extra, 0, 365 days);
        vm.warp(start);
        address a = _actor(0);
        vm.prank(a);
        token.faucet();

        vm.warp(start + COOLDOWN + extra);
        vm.prank(a);
        token.faucet();
        assertEq(token.balanceOf(a), 2 * AMOUNT);
        assertEq(token.nextFaucetTime(a), start + COOLDOWN + extra + COOLDOWN);
    }

    /// @dev Moving tokens changes nobody's turn: the cooldown depends only on who calls the faucet.
    function testFuzz_transfersDoNotAlterCooldown(uint256 start, uint256 sent, uint256 dt) public {
        start = bound(start, 1, type(uint64).max);
        sent = bound(sent, 0, AMOUNT);
        dt = bound(dt, 0, COOLDOWN - 1);
        vm.warp(start);
        address a = _actor(0);
        address b = _actor(1);
        vm.startPrank(a);
        token.faucet();
        token.transfer(b, sent);
        vm.stopPrank();

        assertEq(token.nextFaucetTime(a), start + COOLDOWN);
        assertEq(token.nextFaucetTime(b), 0);

        vm.warp(start + dt);
        vm.prank(a);
        vm.expectRevert(abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, a, start + COOLDOWN));
        token.faucet();
        // the receiver keeps their own turn
        vm.prank(b);
        token.faucet();
        assertEq(token.balanceOf(a) + token.balanceOf(b), 2 * AMOUNT);
    }
}
