// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TestStable} from "src/test-tokens/TestStable.sol";

/// @title TestStableHandler
/// @notice Actors that use the faucet, transfer tokens to each other and let time pass; keeps ghost
///         variables with total handouts, per actor and the instant of each actor's first one.
contract TestStableHandler is Test {
    TestStable public immutable token;
    address[] internal _actors;

    uint256 public totalDrips;
    mapping(address => uint256) public drips;
    mapping(address => uint256) public firstDrip;

    constructor(TestStable token_, address[] memory actors_) {
        token = token_;
        _actors = actors_;
    }

    function actors() external view returns (address[] memory) {
        return _actors;
    }

    function faucet(uint256 actorSeed) external {
        address a = _actors[actorSeed % _actors.length];
        bool ready = block.timestamp >= token.nextFaucetTime(a);
        vm.prank(a);
        try token.faucet() {
            assertTrue(ready);
            if (drips[a] == 0) firstDrip[a] = block.timestamp;
            ++drips[a];
            ++totalDrips;
        } catch {
            assertFalse(ready);
        }
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = _actors[fromSeed % _actors.length];
        address to = _actors[toSeed % _actors.length];
        amount = bound(amount, 0, token.balanceOf(from));
        vm.prank(from);
        token.transfer(to, amount);
    }

    function warp(uint256 dt) external {
        skip(bound(dt, 0, 2 days));
    }
}
