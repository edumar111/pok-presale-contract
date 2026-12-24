// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {TeamVesting} from "src/TeamVesting.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";

/// @notice `TeamVesting` edge cases not covered by `TeamVesting.t.sol`.
contract TeamVestingEdgeTest is Test {
    uint256 internal constant TEAM_AMOUNT = 15_000_000 ether;
    uint64 internal constant START = 1_800_000_000;

    address internal beneficiary = makeAddr("beneficiary");
    address internal newOwner = makeAddr("newOwner");
    address internal stranger = makeAddr("stranger");
    MockERC20 internal token;

    function setUp() public {
        token = new MockERC20("POK", "POK", 18);
    }

    function test_StartInThePastKeepsAbsoluteSchedule() public {
        vm.warp(START);
        uint64 start = 1_700_000_000;
        TeamVesting v = new TeamVesting(beneficiary, start);
        token.mint(address(v), TEAM_AMOUNT);
        // The cliff counts from `start`, not from deployment.
        vm.warp(uint256(start) + 365 days - 1);
        assertEq(v.releasable(address(token)), 0);
        vm.warp(uint256(start) + 365 days);
        assertEq(v.releasable(address(token)), 5_000_000 ether);
    }

    function test_StartInThePastAlreadyFullyVested() public {
        vm.warp(START + 1_095 days);
        TeamVesting v = new TeamVesting(beneficiary, START);
        token.mint(address(v), TEAM_AMOUNT);
        v.release(address(token));
        assertEq(token.balanceOf(beneficiary), TEAM_AMOUNT);
    }

    function test_ReleaseTwiceSameBlockTransfersNothingSecondTime() public {
        TeamVesting v = new TeamVesting(beneficiary, START);
        token.mint(address(v), TEAM_AMOUNT);
        vm.warp(START + 730 days);
        v.release(address(token));
        v.release(address(token));
        assertEq(token.balanceOf(beneficiary), 10_000_000 ether);
        assertEq(v.released(address(token)), 10_000_000 ether);
    }

    function test_NativeEthFollowsSameSchedule() public {
        TeamVesting v = new TeamVesting(beneficiary, START);
        vm.deal(address(this), 3 ether);
        (bool ok,) = address(v).call{value: 3 ether}("");
        assertTrue(ok);

        vm.warp(START + 365 days - 1);
        v.release();
        assertEq(beneficiary.balance, 0);

        vm.warp(START + 365 days);
        v.release();
        assertEq(beneficiary.balance, 1 ether);

        vm.warp(START + 1_095 days);
        v.release();
        assertEq(beneficiary.balance, 3 ether);
        assertEq(address(v).balance, 0);
    }

    function test_TransferOwnershipRedirectsNextRelease() public {
        TeamVesting v = new TeamVesting(beneficiary, START);
        token.mint(address(v), TEAM_AMOUNT);

        vm.warp(START + 365 days);
        v.release(address(token));
        assertEq(token.balanceOf(beneficiary), 5_000_000 ether);

        vm.prank(beneficiary);
        v.transferOwnership(newOwner);
        assertEq(v.owner(), newOwner);

        vm.warp(START + 1_095 days);
        v.release(address(token));
        assertEq(token.balanceOf(newOwner), 10_000_000 ether);
        assertEq(token.balanceOf(beneficiary), 5_000_000 ether);
    }

    function test_RevertWhen_StrangerTransfersOwnership() public {
        TeamVesting v = new TeamVesting(beneficiary, START);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        v.transferOwnership(stranger);
    }

    function test_RevertWhen_StrangerRenouncesOwnership() public {
        TeamVesting v = new TeamVesting(beneficiary, START);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        v.renounceOwnership();
    }
}
