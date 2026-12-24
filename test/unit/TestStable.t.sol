// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, stdError} from "forge-std/Test.sol";
import {TestStable} from "src/test-tokens/TestStable.sol";
import {ITestStable} from "src/interfaces/ITestStable.sol";

/// @title TestStableTest
/// @notice `TestStable` unit tests: faucet, cooldown, exact limits and ERC-20 behavior.
contract TestStableTest is Test {
    uint256 internal constant AMOUNT = 5_000e6;
    uint256 internal constant COOLDOWN = 24 hours;

    TestStable internal token;
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public {
        token = new TestStable("POK Demo Test USDT", "tUSDT");
    }

    function test_metadata() public view {
        assertEq(token.name(), "POK Demo Test USDT");
        assertEq(token.symbol(), "tUSDT");
        assertEq(token.decimals(), 6);
        assertEq(token.totalSupply(), 0);
    }

    function test_constants() public view {
        assertEq(token.FAUCET_AMOUNT(), AMOUNT);
        assertEq(token.FAUCET_COOLDOWN(), COOLDOWN);
    }

    function test_nextFaucetTime_zeroForNewAccount() public view {
        assertEq(token.nextFaucetTime(alice), 0);
    }

    function test_faucet_firstCall() public {
        vm.warp(1_000_000);
        vm.prank(alice);
        token.faucet();
        assertEq(token.balanceOf(alice), AMOUNT);
        assertEq(token.totalSupply(), AMOUNT);
        assertEq(token.nextFaucetTime(alice), 1_000_000 + COOLDOWN);
    }

    function test_faucet_firstCallAtTimestampZeroIsAllowed() public {
        vm.warp(0);
        vm.prank(alice);
        token.faucet();
        assertEq(token.balanceOf(alice), AMOUNT);
    }

    function test_faucet_emitsEvent() public {
        vm.warp(1_000_000);
        vm.expectEmit(true, false, false, true, address(token));
        emit ITestStable.FaucetDripped(alice, AMOUNT, 1_000_000 + COOLDOWN);
        vm.prank(alice);
        token.faucet();
    }

    function test_faucet_revertsOneSecondBeforeCooldown() public {
        vm.warp(1_000_000);
        vm.prank(alice);
        token.faucet();
        uint256 availableAt = 1_000_000 + COOLDOWN;

        vm.warp(availableAt - 1);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, alice, availableAt));
        token.faucet();
        assertEq(token.balanceOf(alice), AMOUNT);
    }

    function test_faucet_succeedsExactlyAtCooldown() public {
        vm.warp(1_000_000);
        vm.prank(alice);
        token.faucet();

        vm.warp(1_000_000 + COOLDOWN);
        vm.prank(alice);
        token.faucet();
        assertEq(token.balanceOf(alice), 2 * AMOUNT);
        assertEq(token.nextFaucetTime(alice), 1_000_000 + 2 * COOLDOWN);
    }

    function test_faucet_succeedsAfterCooldown() public {
        vm.warp(1_000_000);
        vm.prank(alice);
        token.faucet();

        vm.warp(1_000_000 + COOLDOWN + 1);
        vm.prank(alice);
        token.faucet();
        assertEq(token.balanceOf(alice), 2 * AMOUNT);
        assertEq(token.nextFaucetTime(alice), 1_000_000 + COOLDOWN + 1 + COOLDOWN);
    }

    function test_faucet_addressesAreIndependent() public {
        vm.warp(1_000_000);
        vm.prank(alice);
        token.faucet();

        vm.warp(1_000_100);
        vm.prank(bob);
        token.faucet();

        assertEq(token.balanceOf(alice), AMOUNT);
        assertEq(token.balanceOf(bob), AMOUNT);
        assertEq(token.totalSupply(), 2 * AMOUNT);
        assertEq(token.nextFaucetTime(alice), 1_000_000 + COOLDOWN);
        assertEq(token.nextFaucetTime(bob), 1_000_100 + COOLDOWN);
    }

    function test_transfer_doesNotAffectCooldown() public {
        vm.warp(1_000_000);
        vm.startPrank(alice);
        token.faucet();
        token.transfer(bob, AMOUNT);
        vm.stopPrank();

        assertEq(token.nextFaucetTime(bob), 0);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, alice, 1_000_000 + COOLDOWN));
        token.faucet();
    }

    function test_transfer_receiverKeepsOwnTurn() public {
        vm.warp(1_000_000);
        vm.startPrank(alice);
        token.faucet();
        token.transfer(bob, AMOUNT);
        vm.stopPrank();

        vm.prank(bob);
        token.faucet();
        assertEq(token.balanceOf(bob), 2 * AMOUNT);
        assertEq(token.nextFaucetTime(bob), 1_000_000 + COOLDOWN);
        assertEq(token.nextFaucetTime(alice), 1_000_000 + COOLDOWN);
    }

    function test_transfer_senderEmptyBalanceStillBlocked() public {
        vm.warp(1_000_000);
        vm.startPrank(alice);
        token.faucet();
        token.transfer(bob, AMOUNT);
        vm.expectRevert(abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, alice, 1_000_000 + COOLDOWN));
        token.faucet();
        vm.stopPrank();
        assertEq(token.balanceOf(alice), 0);
    }

    function test_faucet_calledFromContract() public {
        FaucetCaller caller = new FaucetCaller();
        vm.warp(1_000_000);
        caller.drip(token);
        assertEq(token.balanceOf(address(caller)), AMOUNT);
        vm.expectRevert(
            abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, address(caller), 1_000_000 + COOLDOWN)
        );
        caller.drip(token);
        vm.warp(1_000_000 + COOLDOWN);
        caller.drip(token);
        assertEq(token.balanceOf(address(caller)), 2 * AMOUNT);
    }

    function test_faucet_highTimestamps() public {
        uint256 t = type(uint64).max;
        vm.warp(t);
        vm.prank(alice);
        token.faucet();
        assertEq(token.nextFaucetTime(alice), t + COOLDOWN);
        vm.warp(t + COOLDOWN);
        vm.prank(alice);
        token.faucet();
        assertEq(token.balanceOf(alice), 2 * AMOUNT);
    }

    function test_faucet_timestampOverflowRevertsInsteadOfWrapping() public {
        vm.warp(type(uint256).max - COOLDOWN + 1);
        vm.prank(alice);
        vm.expectRevert(stdError.arithmeticError);
        token.faucet();
        assertEq(token.balanceOf(alice), 0);
    }

    function test_noMintSurface() public {
        // No owner, mint or burn: only `faucet` mints. The common selectors do not exist.
        bytes[7] memory calls = [
            abi.encodeWithSignature("mint(address,uint256)", alice, 1),
            abi.encodeWithSignature("mint(uint256)", 1),
            abi.encodeWithSignature("burn(uint256)", 1),
            abi.encodeWithSignature("burn(address,uint256)", alice, 1),
            abi.encodeWithSignature("owner()"),
            abi.encodeWithSignature("faucet(address)", alice),
            abi.encodeWithSignature("drip(address,uint256)", alice, 1)
        ];
        for (uint256 i; i < calls.length; ++i) {
            (bool ok,) = address(token).call(calls[i]);
            assertFalse(ok);
        }
        assertEq(token.totalSupply(), 0);
    }

    function test_transfersAndApprovalsNeverChangeSupply() public {
        vm.warp(1_000_000);
        vm.prank(alice);
        token.faucet();
        vm.prank(alice);
        token.approve(bob, AMOUNT);
        vm.prank(bob);
        token.transferFrom(alice, bob, AMOUNT);
        assertEq(token.totalSupply(), AMOUNT);
        assertEq(token.balanceOf(bob), AMOUNT);
    }
}

/// @title FaucetCaller
/// @notice Contract that calls the faucet, to prove that a contract also receives its drop.
contract FaucetCaller {
    function drip(TestStable t) external {
        t.faucet();
    }
}
