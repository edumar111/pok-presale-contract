// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {VestingWallet} from "@openzeppelin/contracts/finance/VestingWallet.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {MockAirdrop} from "test/mocks/MockAirdrop.sol";

/// @notice Community reserve tests: `VestingWallet(eoa, T + 180 days, 0)` with 10M POK.
///         With duration 0 the contract acts as a timelock. Section 6 of `docs/TOKENOMICS.md`.
///
///         OpenZeppelin behavior at the exact second the lock ends (`t == start == end`):
///         `_vestingSchedule` first evaluates `t < start` (false) and then `t >= end` (true), so it
///         returns the full allocation. The linear branch, which would divide by `duration() == 0`, is never reached.
contract CommunityReserveTest is Test {
    uint256 internal constant RESERVE_AMOUNT = 10_000_000 ether;
    uint64 internal constant TGE = 1_800_000_000;
    uint64 internal constant LOCK_END = TGE + 180 days;

    address internal eoa = makeAddr("eoa");
    address internal stranger = makeAddr("stranger");

    VestingWallet internal vesting;
    MockERC20 internal token;
    MockAirdrop internal airdrop;

    function setUp() public {
        vesting = new VestingWallet(eoa, LOCK_END, 0);
        token = new MockERC20("POK", "POK", 18);
        token.mint(address(vesting), RESERVE_AMOUNT);
        airdrop = new MockAirdrop();
    }

    // ------------------------------------------------------------ parameters

    function test_Schedule() public view {
        assertEq(vesting.owner(), eoa);
        assertEq(vesting.start(), uint256(TGE) + 180 days);
        assertEq(vesting.duration(), 0);
        assertEq(vesting.end(), vesting.start());
    }

    // ------------------------------------------------------------ releasable

    function _releasableAt(uint256 timestamp) internal returns (uint256) {
        vm.warp(timestamp);
        return vesting.releasable(address(token));
    }

    function test_Releasable_ZeroAtTge() public {
        assertEq(_releasableAt(TGE), 0);
    }

    function test_Releasable_ZeroOneSecondBeforeLockEnd() public {
        assertEq(_releasableAt(uint256(TGE) + 180 days - 1), 0);
    }

    function test_Releasable_AllAtExactLockEnd() public {
        // Duration 0: at t == start `t >= end` already applies, and everything is released (no division by zero).
        assertEq(_releasableAt(uint256(TGE) + 180 days), RESERVE_AMOUNT);
    }

    function test_Releasable_AllAfterLockEnd() public {
        assertEq(_releasableAt(uint256(TGE) + 180 days + 1), RESERVE_AMOUNT);
        assertEq(_releasableAt(uint256(TGE) + 5 * 365 days), RESERVE_AMOUNT);
    }

    // --------------------------------------------------------------- release

    function test_Release_BeforeLockMovesNothing() public {
        vm.warp(uint256(TGE) + 180 days - 1);
        vesting.release(address(token));
        assertEq(token.balanceOf(eoa), 0);
        assertEq(token.balanceOf(address(vesting)), RESERVE_AMOUNT);
        assertEq(vesting.released(address(token)), 0);
    }

    function test_Release_AfterLockSendsAllToEoa() public {
        vm.warp(uint256(TGE) + 180 days);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit VestingWallet.ERC20Released(address(token), RESERVE_AMOUNT);
        vesting.release(address(token));
        assertEq(token.balanceOf(eoa), RESERVE_AMOUNT);
        assertEq(token.balanceOf(address(vesting)), 0);
    }

    // ---------------------------------------------------- ownership transfer

    function test_Transfer_ReleaseByThirdPartyPaysAirdropNotEoa() public {
        vm.prank(eoa);
        vesting.transferOwnership(address(airdrop));
        assertEq(vesting.owner(), address(airdrop));

        vm.warp(uint256(TGE) + 180 days);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit VestingWallet.ERC20Released(address(token), RESERVE_AMOUNT);
        vm.prank(stranger);
        vesting.release(address(token));

        assertEq(token.balanceOf(address(airdrop)), RESERVE_AMOUNT);
        assertEq(token.balanceOf(eoa), 0);
        assertEq(token.balanceOf(stranger), 0);
        assertEq(token.balanceOf(address(vesting)), 0);
    }

    function test_Transfer_BeforeLockReleaseAfterLock() public {
        vm.warp(uint256(TGE) + 30 days);
        vm.prank(eoa);
        vesting.transferOwnership(address(airdrop));

        // Before the lock ends nothing comes out, not even to the new owner.
        vm.warp(uint256(TGE) + 180 days - 1);
        vesting.release(address(token));
        assertEq(token.balanceOf(address(airdrop)), 0);

        vm.warp(uint256(TGE) + 180 days);
        vesting.release(address(token));
        assertEq(token.balanceOf(address(airdrop)), RESERVE_AMOUNT);
        assertEq(token.balanceOf(eoa), 0);
    }

    function test_RevertWhen_TransferOwnershipByNonOwner() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        vesting.transferOwnership(address(airdrop));
        assertEq(vesting.owner(), eoa);
    }

    function test_RevertWhen_PreviousOwnerTransfersAgainAfterHandover() public {
        vm.prank(eoa);
        vesting.transferOwnership(address(airdrop));

        vm.prank(eoa);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, eoa));
        vesting.transferOwnership(eoa);
    }

    /// @notice Risk stated in section 6: without a prior transfer, releasing after month 6 pays the EOA.
    function test_Risk_NoHandoverReleaseAfterLockPaysEoa() public {
        vm.warp(uint256(TGE) + 180 days + 1);
        vm.prank(stranger);
        vesting.release(address(token));
        assertEq(token.balanceOf(eoa), RESERVE_AMOUNT);
        assertEq(token.balanceOf(address(airdrop)), 0);
    }

    /// @notice If the EOA transfers ownership after releasing, there is nothing left to send to the airdrop.
    function test_Risk_HandoverAfterReleaseLeavesNothingForAirdrop() public {
        vm.warp(uint256(TGE) + 180 days);
        vm.prank(eoa);
        vesting.release(address(token));

        vm.prank(eoa);
        vesting.transferOwnership(address(airdrop));
        vesting.release(address(token));
        assertEq(token.balanceOf(address(airdrop)), 0);
        assertEq(token.balanceOf(eoa), RESERVE_AMOUNT);
    }
}
