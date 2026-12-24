// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleClaim} from "src/interfaces/IPresaleClaim.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

contract PresaleTest is PresaleBase {
    /* ------------------------------ constructor ------------------------------ */

    function test_constructorHoldsTokens() public view {
        // the constructor receives no tokens: the balance comes from the direct mint in setUp
        assertEq(saleToken.balanceOf(address(presale)), MAX);
        assertEq(presale.maxSellingAmount(), MAX);
    }

    function test_constructorAcceptsTokenWithoutCode() public {
        address noCode = makeAddr("noCode");
        assertEq(noCode.code.length, 0);
        Presale p = _deploy(noCode, address(usdt), receiver, _phases());
        assertEq(p.saleTokenAddress(), noCode);
    }

    function test_constructorRejectsZeroPrice() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[1].price = 0;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ZeroPrice.selector, 1));
        _deploy(address(saleToken), address(usdt), receiver, ph);
    }

    function test_constructorRejectsCapMismatch() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[2].cap = 1 ether;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.CapsMismatch.selector, 2 * PHASE_CAP + 1 ether, MAX));
        _deploy(address(saleToken), address(usdt), receiver, ph);
    }

    function test_constructorRejectsZeroAddress() public {
        vm.expectRevert(IPresaleErrors.ZeroAddress.selector);
        _deploy(address(saleToken), address(usdt), address(0), _phases());
    }

    function test_constructorRejectsUnorderedPhases() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[1].endTime = start + 500;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PhasesNotOrdered.selector, 1));
        _deploy(address(saleToken), address(usdt), receiver, ph);
    }

    // Additional constructor validation cases (coverage of each error)

    function test_constructorRejectsStartInPast() public {
        start = vm.getBlockTimestamp() - 1;
        vm.expectRevert(IPresaleErrors.StartInPast.selector);
        _deploy(address(saleToken), address(usdt), receiver, _phases());
    }

    function test_constructorAcceptsStartNow() public {
        start = vm.getBlockTimestamp();
        end = start + 5000;
        Presale p = _deploy(address(saleToken), address(usdt), receiver, _phases());
        assertEq(p.startingTime(), start);
    }

    function test_constructorRejectsInvalidSaleWindow() public {
        end = start;
        vm.expectRevert(IPresaleErrors.InvalidSaleWindow.selector);
        _deploy(address(saleToken), address(usdt), receiver, _phases());
    }

    function test_constructorRejectsZeroCap() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = 0;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ZeroCap.selector, 0));
        _deploy(address(saleToken), address(usdt), receiver, ph);
    }

    function test_constructorRejectsPhaseAfterEnd() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[2].endTime = end + 1;
        vm.expectRevert(IPresaleErrors.PhaseEndsAfterSale.selector);
        _deploy(address(saleToken), address(usdt), receiver, ph);
        ph[2].endTime = end; // valid at the exact limit
        _deploy(address(saleToken), address(usdt), receiver, ph);
    }

    function test_constructorRejectsZeroMaxSellingAmount() public {
        vm.expectRevert(IPresaleErrors.ZeroMaxSellingAmount.selector);
        new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(feed),
            0,
            start,
            end,
            IPresale.BuyLimits(MIN_BUY, MAX_WALLET),
            _phases()
        );
    }

    /* -------------------------------- unfunded -------------------------------- */

    function _unfunded() internal returns (Presale p, MockERC20 token) {
        token = new MockERC20("Sale2", "SALE2", 18);
        p = _deploy(address(token), address(usdt), receiver, _phases());
        vm.warp(start);
    }

    function test_buyWithStableUnfundedReverts() public {
        (Presale p, MockERC20 token) = _unfunded();
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PresaleNotFunded.selector, 0, MAX));
        p.buyWithStable(address(usdt), 50e6, 0);

        token.mint(address(p), MAX - 1);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PresaleNotFunded.selector, MAX - 1, MAX));
        p.buyWithStable(address(usdt), 50e6, 0);

        // with the exact balance, the purchase goes through
        token.mint(address(p), 1);
        vm.prank(alice);
        usdt.approve(address(p), 50e6);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 50e6, 0);
        assertEq(p.purchased(alice), 5000 ether);
    }

    function test_buyWithEtherUnfundedReverts() public {
        (Presale p, MockERC20 token) = _unfunded();
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PresaleNotFunded.selector, 0, MAX));
        p.buyWithEther{value: 1 ether}(0);

        token.mint(address(p), MAX - 1);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PresaleNotFunded.selector, MAX - 1, MAX));
        p.buyWithEther{value: 1 ether}(0);

        token.mint(address(p), 1);
        vm.prank(alice);
        p.buyWithEther{value: 1 ether}(0);
        assertEq(p.purchased(alice), 200_000 ether);
    }

    /* ------------------------------- purchases ------------------------------- */

    function test_buyBeforeStartReverts() public {
        vm.warp(start - 1);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleNotStarted.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_buyAfterEndReverts() public {
        vm.warp(end + 1);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleEnded.selector);
        presale.buyWithStable(address(usdt), 100e6, 0);
    }

    function test_buyWithUsdt6Decimals() public {
        vm.warp(start);
        vm.expectEmit(true, true, false, true);
        emit IPresale.TokenBuy(alice, address(usdt), 50e6, 50 ether, 5000 ether, 0);
        _buyUsdt(alice, 50e6); // USD 50 / USD 0.010 = 5000 tokens
        assertEq(presale.purchased(alice), 5000 ether);
        assertEq(usdt.balanceOf(receiver), 50e6);
        assertEq(presale.totalSold(), 5000 ether);
    }

    function test_buyWithStable18Decimals() public {
        vm.warp(start);
        vm.prank(alice);
        presale.buyWithStable(address(usdc), 50 ether, 0);
        assertEq(presale.purchased(alice), 5000 ether);
    }

    function test_buyWithEther() public {
        vm.warp(start);
        vm.prank(alice);
        presale.buyWithEther{value: 1 ether}(0); // USD 2000 / USD 0.010 = 200,000
        assertEq(presale.purchased(alice), 200_000 ether);
        assertEq(receiver.balance, 1 ether);
    }

    function test_incorrectTokenReverts() public {
        vm.warp(start);
        MockERC20 other = new MockERC20("X", "X", 6);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UnsupportedPaymentToken.selector, address(other)));
        presale.buyWithStable(address(other), 1e6, 0);
    }

    function test_dustAmountRevertsBelowMin() public {
        vm.warp(start);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 0, MIN_BUY));
        presale.buyWithStable(address(usdt), 0, 0);
    }

    function test_amountTooSmallStillGuarded() public {
        // no limits and the maximum phase price (uint32): 1 wei of USDC buys not even one token wei
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = type(uint32).max;
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, ph);
        saleToken.mint(address(p), MAX);
        vm.warp(start);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.AmountTooSmall.selector);
        p.buyWithStable(address(usdc), 1, 0);
    }

    function test_blacklist() public {
        vm.warp(start);
        vm.expectEmit(true, false, false, true);
        emit IPresale.Blacklisted(alice, true);
        presale.blackList(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UserBlacklisted.selector, alice));
        presale.buyWithStable(address(usdt), 10e6, 0);
        presale.removeBlacklist(alice);
        assertFalse(presale.isBlacklisted(alice));
        _buyUsdt(alice, 10e6);
    }

    function test_blacklistOnlyOwner() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        presale.blackList(bob);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        presale.removeBlacklist(bob);
    }

    /// @dev Stablecoin decimals are read in the constructor: more than 18 reverts on deployment.
    function test_unsupportedDecimalsReverts() public {
        MockERC20 weird = new MockERC20("W", "W", 19);
        IPresale.Phase[3] memory ph = _phases();
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UnsupportedDecimals.selector, 19));
        this.deployWithStables(address(weird), address(usdc), ph);
    }

    function test_unsupportedDecimalsUsdcReverts() public {
        MockERC20 weird = new MockERC20("W", "W", 19);
        IPresale.Phase[3] memory ph = _phases();
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UnsupportedDecimals.selector, 19));
        this.deployWithStables(address(usdt), address(weird), ph);
    }

    function test_eighteenDecimalsStableAccepted() public {
        MockERC20 edge = new MockERC20("E", "E", 18);
        Presale p = this.deployWithStables(address(edge), address(usdc), _phases());
        assertEq(p.usdtAddress(), address(edge));
    }

    /// @dev External so that `vm.expectRevert` sees the constructor revert and not the one from the helper call.
    function deployWithStables(address usdt_, address usdc_, IPresale.Phase[3] memory ph) external returns (Presale) {
        return new Presale(
            address(saleToken),
            usdt_,
            usdc_,
            receiver,
            address(feed),
            MAX,
            start,
            end,
            IPresale.BuyLimits(MIN_BUY, MAX_WALLET),
            ph
        );
    }

    function test_buyWithEtherTransferFailReverts() public {
        // address(usdt) does not accept ETH
        Presale p = _deploy(address(saleToken), address(usdt), address(usdt), _phases());
        saleToken.mint(address(p), MAX);
        vm.warp(start);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.EthTransferFailed.selector);
        p.buyWithEther{value: 1 ether}(0);
    }

    /* -------------------------------- oracle --------------------------------- */

    function test_oracleStaleReverts() public {
        uint256 updatedAt = feed.updatedAt();
        vm.warp(start + 10 hours);
        // phase 1 has already expired but the feed is stale
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, updatedAt));
        presale.getEtherPrice();
    }

    function test_oracleStalenessBoundary() public {
        uint256 updatedAt = feed.updatedAt();
        vm.warp(updatedAt + presale.MAX_ORACLE_STALENESS());
        assertEq(presale.getEtherPrice(), ETH_PRICE * 1e10); // valid at the exact limit
        vm.warp(updatedAt + presale.MAX_ORACLE_STALENESS() + 1);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, updatedAt));
        presale.getEtherPrice();
    }

    function test_oracleZeroTimestampReverts() public {
        feed.set(int256(ETH_PRICE), 0);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, 0));
        presale.getEtherPrice();
    }

    function test_oracleNegativeOrZeroReverts() public {
        feed.set(0, vm.getBlockTimestamp());
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidOraclePrice.selector, int256(0)));
        presale.getEtherPrice();
        feed.set(-1, vm.getBlockTimestamp());
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InvalidOraclePrice.selector, int256(-1)));
        presale.getEtherPrice();
    }

    function test_oracleStaleRoundReverts() public {
        feed.setRounds(5, 4);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOracleRound.selector, 5, 4));
        presale.getEtherPrice();
    }

    /* --------------------------------- claim --------------------------------- */

    function test_claim() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6);

        uint256 tge = end + presale.MAX_CLAIM_START_DELAY();
        vm.warp(tge - 1); // one second before TGE nothing can be claimed yet
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, tge));
        presale.claim();

        vm.warp(_fullyVestedTime());
        vm.expectEmit(true, false, false, true);
        emit IPresaleClaim.TokensClaimed(alice, 5000 ether);
        vm.prank(alice);
        presale.claim();
        assertEq(saleToken.balanceOf(alice), 5000 ether);
        assertEq(presale.totalClaimed(), 5000 ether);
        assertEq(presale.claimed(alice), presale.purchased(alice));

        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
        presale.claim();
    }

    /* ------------------------- emergency withdrawal -------------------------- */

    function test_emergencyWithdrawOtherTokenAndOnlyOwner() public {
        usdt.mint(address(presale), 5e6);
        vm.expectEmit(true, false, false, true);
        emit IPresale.EmergencyWithdraw(address(usdt), 5e6);
        presale.emergencyERC20Withdraw(address(usdt), 5e6);
        assertEq(usdt.balanceOf(owner), 5e6);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        presale.emergencyERC20Withdraw(address(usdt), 1);
    }

    function test_ownable2Step() public {
        presale.transferOwnership(bob);
        assertEq(presale.owner(), owner);
        vm.prank(bob);
        presale.acceptOwnership();
        assertEq(presale.owner(), bob);
    }
}
