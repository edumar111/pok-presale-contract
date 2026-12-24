// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "script/Deploy.s.sol";

/// @dev Shifts the deployer nonce by `shift` positions between the presale and the token.
contract NonceShiftDeploy is Deploy {
    uint64 public shift;

    function setShift(uint64 shift_) external {
        shift = shift_;
    }

    function _beforeTokenDeploy(address deployer) internal override {
        vm.setNonce(deployer, vm.getNonce(deployer) + shift);
    }
}

/// @notice Properties of the deployment script with random times and nonce.
contract DeployFuzzTest is Test {
    uint256 internal constant MAX_TGE_DELAY = 30 days;
    uint256 internal constant RESERVE_DELAY = 180 days;
    uint256 internal constant TOTAL = 100_000_000 ether;
    uint256 internal constant START_DELAY = 15 minutes;

    Deploy internal script;
    address internal deployer;

    function setUp() public {
        vm.chainId(31337);
        deployer = makeAddr("deployer");
        script = new Deploy();
    }

    /// @dev With any valid time: token at the precomputed address, exact distribution and aligned TGE.
    function testFuzz_deploy_alwaysConsistent(uint256 startDelay, uint256 phaseDuration, uint256 tgeDelay) public {
        Deploy.DeployParams memory p = Deploy.DeployParams(
            bound(startDelay, 0, 365 days), bound(phaseDuration, 1, 365 days), bound(tgeDelay, 0, MAX_TGE_DELAY)
        );
        Deploy.Deployment memory d = script.deploy(deployer, p);

        assertEq(address(d.token), d.predictedToken);
        assertEq(d.presale.saleTokenAddress(), address(d.token));

        assertEq(d.token.balanceOf(address(d.presale)), 30_000_000 ether);
        assertEq(d.token.balanceOf(address(d.treasury)), 25_000_000 ether);
        assertEq(d.token.balanceOf(deployer), 20_000_000 ether);
        assertEq(d.token.balanceOf(address(d.team)), 15_000_000 ether);
        assertEq(d.token.balanceOf(address(d.reserve)), 10_000_000 ether);
        assertEq(d.token.totalSupply(), TOTAL);

        assertEq(d.startingTime, block.timestamp + p.startDelay);
        assertEq(d.endingTime, d.startingTime + 3 * p.phaseDuration);
        assertEq(d.tge, d.endingTime + p.tgeDelay);
        assertEq(d.presale.startingTime(), d.startingTime);
        assertEq(d.presale.endingTime(), d.endingTime);
        assertEq(d.presale.claimStart(), d.tge);
        assertEq(d.team.start(), d.tge);
        assertEq(d.treasury.start(), d.tge);
        assertEq(d.reserve.start(), d.tge + RESERVE_DELAY);
        for (uint256 i; i < 3; ++i) {
            (,, uint256 endTime,) = d.presale.phases(i);
            assertEq(endTime, d.startingTime + (i + 1) * p.phaseDuration);
        }
    }

    /// @dev Any change to the nonce (>= 1) before the token reverts with `TokenAddressMismatch`.
    function testFuzz_deploy_revertsWhenNonceShifted(uint64 shift, uint64 initialNonce) public {
        NonceShiftDeploy h = new NonceShiftDeploy();
        h.setShift(uint64(bound(shift, 1, 1_000_000)));
        vm.setNonce(deployer, uint64(bound(initialNonce, 0, 1_000_000)));
        vm.expectPartialRevert(Deploy.TokenAddressMismatch.selector);
        h.deploy(deployer, Deploy.DeployParams(START_DELAY, 7 days, 0));
    }

    /// @dev A deployer with history (arbitrary initial nonce) also gets the precomputed address.
    function testFuzz_deploy_withNonZeroInitialNonce(uint64 initialNonce) public {
        vm.setNonce(deployer, uint64(bound(initialNonce, 1, 1_000_000)));
        Deploy.Deployment memory d = script.deploy(deployer, Deploy.DeployParams(START_DELAY, 7 days, 0));
        assertEq(address(d.token), d.predictedToken);
        assertEq(d.token.totalSupply(), TOTAL);
        assertEq(d.token.balanceOf(address(d.presale)), 30_000_000 ether);
    }
}
