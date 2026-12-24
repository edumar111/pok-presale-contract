// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {ReentrantEthReceiver} from "test/mocks/ReentrantEthReceiver.sol";

/// @notice Reentrancy from the funds receiver while the ETH of a purchase is forwarded (manual review,
///         attack "reenter from the ETH receiver"). The receiver is immutable, so a presale is deployed
///         whose receiver is a hostile contract that tries to reenter through every `nonReentrant` path.
contract ReentrancyEthTest is PresaleBase {
    ReentrantEthReceiver internal hostile;
    Presale internal p;

    function setUp() public override {
        super.setUp();
        hostile = new ReentrantEthReceiver();
        p = _deploy(address(saleToken), address(usdt), address(hostile), _phases());
        saleToken.mint(address(p), MAX);
        usdt.mint(address(hostile), 1_000e6);
        vm.prank(address(hostile));
        usdt.approve(address(p), type(uint256).max);
        vm.warp(start);
    }

    function _assertBlocked() internal view {
        assertFalse(hostile.reentered(), "reentrancy succeeded");
        assertEq(hostile.lastError(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector));
    }

    /// @dev Reentering `buyWithEther` reverts with the guard; the outer purchase completes on its own and the receiver
    ///      already sees `totalSold` updated (effects before interaction).
    function test_receiverCannotReenterBuyWithEther() public {
        hostile.configure(p, ReentrantEthReceiver.Mode.BuyEther, address(0));
        vm.prank(alice);
        p.buyWithEther{value: 0.5 ether}(0);

        _assertBlocked();
        uint256 sold = p.totalSold();
        assertEq(hostile.totalSoldSeen(), sold, "state was not written before the transfer");
        assertEq(p.purchased(address(hostile)), 0);
        assertEq(address(hostile).balance, 0.5 ether);
        assertEq(address(p).balance, 0);
    }

    function test_receiverCannotReenterBuyWithStable() public {
        hostile.configure(p, ReentrantEthReceiver.Mode.BuyStable, address(usdt));
        vm.prank(alice);
        p.buyWithEther{value: 0.5 ether}(0);

        _assertBlocked();
        assertEq(p.purchased(address(hostile)), 0);
        assertEq(usdt.balanceOf(address(hostile)), 1_000e6);
    }

    function test_receiverCannotReenterClaim() public {
        hostile.configure(p, ReentrantEthReceiver.Mode.Claim, address(0));
        vm.prank(alice);
        p.buyWithEther{value: 0.5 ether}(0);

        _assertBlocked();
        assertEq(p.totalClaimed(), 0);
    }
}
