// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {TestStable} from "src/test-tokens/TestStable.sol";
import {TestStableHandler} from "test/invariant/handlers/TestStableHandler.sol";

/// @title TestStableInvariantTest
/// @notice With transfers between actors and time mixed in, the faucet remains the only issuance and the
///         per-address cap depends only on who calls it.
contract TestStableInvariantTest is StdInvariant, Test {
    uint256 internal constant AMOUNT = 5_000e6;
    uint256 internal constant COOLDOWN = 24 hours;

    TestStable internal token;
    TestStableHandler internal handler;

    function setUp() public {
        token = new TestStable("POK Demo Test USDT", "tUSDT");
        address[] memory actors = new address[](4);
        for (uint256 i; i < actors.length; ++i) {
            actors[i] = makeAddr(string.concat("actor", vm.toString(i)));
        }
        vm.warp(1_700_000_000);
        handler = new TestStableHandler(token, actors);
        targetContract(address(handler));
    }

    function invariant_supplyEqualsDrips() public view {
        assertEq(token.totalSupply(), handler.totalDrips() * AMOUNT);
    }

    function invariant_balancesSumToSupply() public view {
        address[] memory actors = handler.actors();
        uint256 sum;
        for (uint256 i; i < actors.length; ++i) {
            sum += token.balanceOf(actors[i]);
        }
        assertEq(sum, token.totalSupply());
    }

    function invariant_dripsPerActorBoundedByElapsedTime() public view {
        address[] memory actors = handler.actors();
        for (uint256 i; i < actors.length; ++i) {
            uint256 n = handler.drips(actors[i]);
            if (n == 0) continue;
            assertLe(n, (block.timestamp - handler.firstDrip(actors[i])) / COOLDOWN + 1);
        }
    }
}
