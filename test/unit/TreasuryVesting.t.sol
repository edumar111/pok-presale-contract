// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {VestingWallet} from "@openzeppelin/contracts/finance/VestingWallet.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";

/// @notice Treasury tests: `VestingWallet(beneficiary, T, 730 days)` with 25M POK, no code of its own.
contract TreasuryVestingTest is Test {
    uint256 internal constant TREASURY_AMOUNT = 25_000_000 ether;
    uint64 internal constant START = 1_800_000_000;
    uint64 internal constant DURATION = 730 days;

    address internal beneficiary = makeAddr("beneficiary");
    address internal stranger = makeAddr("stranger");

    VestingWallet internal vesting;
    MockERC20 internal token;

    function setUp() public {
        vesting = new VestingWallet(beneficiary, START, DURATION);
        token = new MockERC20("POK", "POK", 18);
        token.mint(address(vesting), TREASURY_AMOUNT);
    }

    // ------------------------------------------------------------ parameters

    function test_Schedule() public view {
        assertEq(vesting.owner(), beneficiary);
        assertEq(vesting.start(), START);
        assertEq(vesting.duration(), 730 days);
        assertEq(vesting.end(), uint256(START) + 730 days);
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

    function test_Releasable_OneSecondAfterStart() public {
        // 25_000_000e18 / 63_072_000 = 396_372_399_797_057_331.8: rounded down.
        assertEq(_releasableAt(uint256(START) + 1), 396_372_399_797_057_331);
    }

    function test_Releasable_HalfAtDay365() public {
        assertEq(_releasableAt(uint256(START) + 365 days), 12_500_000 ether);
    }

    function test_Releasable_JustBeforeAndAfterHalf() public {
        uint256 half = uint256(START) + 365 days;
        uint256 before_ = _releasableAt(half - 1);
        uint256 after_ = _releasableAt(half + 1);
        assertLt(before_, 12_500_000 ether);
        assertGt(after_, 12_500_000 ether);
        assertEq(before_, TREASURY_AMOUNT * (365 days - 1) / 730 days);
        assertEq(after_, TREASURY_AMOUNT * (365 days + 1) / 730 days);
    }

    function test_Releasable_OneSecondBeforeEnd() public {
        uint256 vested = _releasableAt(uint256(START) + 730 days - 1);
        assertEq(vested, TREASURY_AMOUNT * (730 days - 1) / 730 days);
        assertLt(vested, TREASURY_AMOUNT);
    }

    function test_Releasable_AllAtDay730() public {
        assertEq(_releasableAt(uint256(START) + 730 days), TREASURY_AMOUNT);
    }

    function test_Releasable_CappedLongAfterEnd() public {
        assertEq(_releasableAt(uint256(START) + 730 days + 1), TREASURY_AMOUNT);
        assertEq(_releasableAt(uint256(START) + 10 * 730 days), TREASURY_AMOUNT);
    }

    // --------------------------------------------------------------- release

    function test_Release_BeforeStartTransfersNothing() public {
        vm.warp(START - 1);
        vesting.release(address(token));
        assertEq(token.balanceOf(beneficiary), 0);
        assertEq(token.balanceOf(address(vesting)), TREASURY_AMOUNT);
    }

    function test_Release_HalfEmitsEventAndPaysOwner() public {
        vm.warp(uint256(START) + 365 days);
        vm.expectEmit(true, false, false, true, address(vesting));
        emit VestingWallet.ERC20Released(address(token), 12_500_000 ether);
        vesting.release(address(token));
        assertEq(token.balanceOf(beneficiary), 12_500_000 ether);
        assertEq(token.balanceOf(address(vesting)), 12_500_000 ether);
        assertEq(vesting.released(address(token)), 12_500_000 ether);
    }

    function test_Release_SeveralReleasesTotalExactly25M() public {
        uint256[4] memory times = [
            uint256(START) + 100 days, uint256(START) + 365 days, uint256(START) + 500 days, uint256(START) + 730 days
        ];
        for (uint256 i = 0; i < times.length; i++) {
            vm.warp(times[i]);
            vesting.release(address(token));
            assertLe(token.balanceOf(beneficiary), TREASURY_AMOUNT);
        }
        assertEq(token.balanceOf(beneficiary), TREASURY_AMOUNT);
        assertEq(token.balanceOf(address(vesting)), 0);
        assertEq(vesting.released(address(token)), TREASURY_AMOUNT);
    }

    function test_Release_TwiceInSameBlockPaysOnce() public {
        vm.warp(uint256(START) + 365 days);
        vesting.release(address(token));
        vesting.release(address(token));
        assertEq(token.balanceOf(beneficiary), 12_500_000 ether);
    }

    function test_Release_CalledByThirdPartyPaysOwner() public {
        vm.warp(uint256(START) + 730 days);
        vm.prank(stranger);
        vesting.release(address(token));
        assertEq(token.balanceOf(beneficiary), TREASURY_AMOUNT);
        assertEq(token.balanceOf(stranger), 0);
    }
}
