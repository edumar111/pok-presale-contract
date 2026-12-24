// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {VestingWallet} from "@openzeppelin/contracts/finance/VestingWallet.sol";
import {TeamVesting} from "src/TeamVesting.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";

/// @notice `TeamVesting` unit tests: schedule, cliff and release with 15M POK.
contract TeamVestingTest is Test {
    uint256 internal constant TEAM_AMOUNT = 15_000_000 ether;
    uint256 internal constant CLIFF_AMOUNT = 5_000_000 ether;
    uint64 internal constant START = 1_800_000_000;

    address internal beneficiary = makeAddr("beneficiary");
    address internal stranger = makeAddr("stranger");

    TeamVesting internal vesting;
    MockERC20 internal token;

    function setUp() public {
        vesting = new TeamVesting(beneficiary, START);
        token = new MockERC20("POK", "POK", 18);
        token.mint(address(vesting), TEAM_AMOUNT);
    }

    // ------------------------------------------------------------ parameters

    function test_Constants() public view {
        assertEq(vesting.CLIFF_DURATION(), 31_536_000);
        assertEq(vesting.VESTING_DURATION(), 94_608_000);
    }

    function test_Schedule() public view {
        assertEq(vesting.owner(), beneficiary);
        assertEq(vesting.start(), START);
        assertEq(vesting.cliff(), uint256(START) + 365 days);
        assertEq(vesting.duration(), 1_095 days);
        assertEq(vesting.end(), uint256(START) + 1_095 days);
    }

    function test_Constructor_RevertsWithZeroBeneficiary() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new TeamVesting(address(0), START);
    }

    // ------------------------------------------------------------ releasable

    function _releasableAt(uint256 timestamp) internal returns (uint256) {
        vm.warp(timestamp);
        return vesting.releasable(address(token));
    }

    function test_Releasable_ZeroBeforeStart() public {
        assertEq(_releasableAt(START - 1), 0);
    }

    function test_Releasable_ZeroAtStart() public {
        assertEq(_releasableAt(START), 0);
    }

    function test_Releasable_ZeroOneSecondBeforeCliff() public {
        assertEq(_releasableAt(uint256(START) + 365 days - 1), 0);
    }

    function test_Releasable_AtCliff() public {
        assertEq(_releasableAt(uint256(START) + 365 days), CLIFF_AMOUNT);
    }

    function test_Releasable_OneSecondAfterCliff() public {
        // 15_000_000e18 * 31_536_001 / 94_608_000, rounded down.
        assertEq(_releasableAt(uint256(START) + 365 days + 1), CLIFF_AMOUNT + 158_548_959_918_822_932);
    }

    function test_Releasable_AtMonth24() public {
        assertEq(_releasableAt(uint256(START) + 730 days), 10_000_000 ether);
    }

    function test_Releasable_OneSecondBeforeEnd() public {
        assertEq(_releasableAt(uint256(START) + 1_095 days - 1), 14_999_999_841_451_040_081_177_067);
    }

    function test_Releasable_AtEnd() public {
        assertEq(_releasableAt(uint256(START) + 1_095 days), TEAM_AMOUNT);
    }

    function test_Releasable_CappedLongAfterEnd() public {
        assertEq(_releasableAt(uint256(START) + 2 * 1_095 days), TEAM_AMOUNT);
    }

    // --------------------------------------------------------------- release

    function test_Release_BeforeCliffTransfersNothing() public {
        vm.warp(uint256(START) + 365 days - 1);
        vesting.release(address(token));
        assertEq(token.balanceOf(beneficiary), 0);
        assertEq(token.balanceOf(address(vesting)), TEAM_AMOUNT);
    }

    function test_Release_CliffAndEndTotalExactly15M() public {
        vm.warp(uint256(START) + 365 days);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit VestingWallet.ERC20Released(address(token), CLIFF_AMOUNT);
        vesting.release(address(token));
        assertEq(token.balanceOf(beneficiary), CLIFF_AMOUNT);

        vm.warp(uint256(START) + 1_095 days);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit VestingWallet.ERC20Released(address(token), TEAM_AMOUNT - CLIFF_AMOUNT);
        vesting.release(address(token));

        assertEq(token.balanceOf(beneficiary), TEAM_AMOUNT);
        assertEq(token.balanceOf(address(vesting)), 0);
        assertEq(vesting.released(address(token)), TEAM_AMOUNT);
    }

    function test_Release_CalledByThirdPartyPaysOwner() public {
        vm.warp(uint256(START) + 730 days);
        vm.prank(stranger);
        vesting.release(address(token));
        assertEq(token.balanceOf(beneficiary), 10_000_000 ether);
        assertEq(token.balanceOf(stranger), 0);
    }
}
