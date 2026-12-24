// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {MutableDecimalsERC20} from "test/mocks/MutableDecimalsERC20.sol";
import {RevertingDecimalsToken} from "test/mocks/RevertingDecimalsToken.sol";

/// @notice Edge cases of the packed storage and the immutable decimals.
contract PresaleStorageEdgeTest is PresaleBase {
    uint256 internal constant MAX_CAP = type(uint96).max;
    uint256 internal constant MAX_PRICE = type(uint32).max;
    uint256 internal constant MAX_END = type(uint32).max;

    function _deployWith(
        address usdt_,
        address usdc_,
        uint256 maxSelling_,
        uint256 endingTime_,
        IPresale.Phase[3] memory ph
    ) internal returns (Presale p) {
        p = new Presale(
            address(saleToken),
            usdt_,
            usdc_,
            receiver,
            address(feed),
            maxSelling_,
            start,
            endingTime_,
            IPresale.BuyLimits(1, type(uint256).max),
            ph
        );
        saleToken.mint(address(p), maxSelling_);
    }

    /* ------------------- purchase crossing a phase with a cap near the uint96 maximum ------------------- */

    /// @dev Phase 0 with cap `uint96.max` at price 1 (USD 0.000001): the exact cap cost is paid with 18-dec USDC.
    function _bigPhase0() internal returns (Presale p, uint256 costUsd) {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = MAX_CAP;
        ph[0].price = 1;
        p = _deployWith(address(usdt), address(usdc), MAX_CAP + 2 * PHASE_CAP, end, ph);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
        costUsd = (MAX_CAP + 1e6 - 1) / 1e6; // ceil(cap * price / 1e6)
        vm.warp(start);
    }

    function test_buyCrossesPhaseAtBoundWithMaxCap() public {
        (Presale p, uint256 cost) = _bigPhase0();
        uint256 extra = 100e18; // 100 USD that fall into phase 1 at 0.015
        vm.prank(alice);
        p.buyWithStable(address(usdc), cost + extra, 0);

        uint256 expected1 = extra * 1e6 / PRICE_2;
        (uint256 cap0,,, uint256 sold0) = p.phases(0);
        (,,, uint256 sold1) = p.phases(1);
        assertEq(sold0, cap0);
        assertEq(sold0, MAX_CAP);
        assertEq(sold1, expected1);
        assertEq(p.totalSold(), MAX_CAP + expected1);
        assertEq(p.purchased(alice), MAX_CAP + expected1);
        assertEq(p.currentPhase(), 1);
    }

    /// @dev One wei of USD below the exact cost of the cap: phase 0 is not exhausted; with the exact cost it is, and
    ///      phase 1 receives nothing.
    function test_buyJustBelowAndExactlyAtPhaseBoundWithMaxCap() public {
        (Presale p, uint256 cost) = _bigPhase0();
        vm.prank(alice);
        p.buyWithStable(address(usdc), cost - 1, 0);
        (,,, uint256 sold0) = p.phases(0);
        assertEq(sold0, (cost - 1) * 1e6);
        assertLt(sold0, MAX_CAP);
        assertEq(p.currentPhase(), 0);

        // the rest of the cap costs 1 wei USD and sells out; the surplus (cost-(cost-1)=1) never reaches phase 1
        vm.prank(alice);
        p.buyWithStable(address(usdc), 1, 0);
        (,,, sold0) = p.phases(0);
        assertEq(sold0, MAX_CAP);
        (,,, uint256 sold1) = p.phases(1);
        assertEq(sold1, 0);
        assertEq(p.totalSold(), MAX_CAP);
    }

    /// @dev With the whole phase 0 cap sold, buying again falls entirely into phase 1 without touching phase 0 `sold`.
    function test_afterMaxCapPhaseSoldOutNextBuyGoesToPhaseOne() public {
        (Presale p, uint256 cost) = _bigPhase0();
        vm.prank(alice);
        p.buyWithStable(address(usdc), cost, 0);
        vm.prank(alice);
        p.buyWithStable(address(usdc), 15e18, 0);
        (,,, uint256 sold0) = p.phases(0);
        (,,, uint256 sold1) = p.phases(1);
        assertEq(sold0, MAX_CAP);
        assertEq(sold1, 15e18 * 1e6 / PRICE_2);
    }

    /* ------------------------------ price and date at the uint32 maximum ------------------------------- */

    function test_buyAtMaxPriceIsExact() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].price = MAX_PRICE;
        Presale p = _deployWith(address(usdt), address(usdc), MAX, end, ph);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);
        vm.warp(start);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 1_000e6, 0);
        assertEq(p.purchased(alice), 1_000e18 * 1e6 / MAX_PRICE);
        (, uint256 price,,) = p.phases(0);
        assertEq(price, MAX_PRICE);
    }

    /// @dev `endTime == uint32.max`: phase 2 sells until the last second; at `endingTime` it has expired (SoldOut);
    ///      one second later the sale is over. Claiming with dates above 2^32 is not truncated.
    function test_endTimeAtUint32MaxBoundaryAndClaimBeyondIt() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[2].endTime = MAX_END;
        Presale p = _deployWith(address(usdt), address(usdc), MAX, MAX_END, ph);
        vm.prank(alice);
        usdt.approve(address(p), type(uint256).max);

        vm.warp(MAX_END - 1);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 100e6, 0);
        assertEq(p.purchased(alice), 100e18 * 1e6 / PRICE_3);
        assertEq(p.getPhase(2).sold, 100e18 * 1e6 / PRICE_3);
        assertEq(p.getPhase(2).endTime, MAX_END);

        vm.warp(MAX_END);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 100e6, 0);

        vm.warp(MAX_END + 1);
        vm.prank(alice);
        vm.expectRevert(IPresaleErrors.SaleEnded.selector);
        p.buyWithStable(address(usdt), 100e6, 0);

        // TGE = endingTime + 30 d > 2^32; everything is released 90 d later
        vm.warp(MAX_END + p.MAX_CLAIM_START_DELAY() + p.VESTING_DURATION());
        vm.prank(alice);
        p.claim();
        assertEq(p.claimed(alice), p.purchased(alice));
        assertEq(saleToken.balanceOf(alice), p.purchased(alice));
    }

    /* --------------------------------------- stablecoin decimals ---------------------------------------- */

    function test_revertingDecimalsStableFailsAtDeploy() public {
        RevertingDecimalsToken bad = new RevertingDecimalsToken();
        IPresale.Phase[3] memory ph = _phases();
        vm.expectRevert(RevertingDecimalsToken.NoDecimals.selector);
        this.deployStables(address(bad), address(usdc), ph);
        vm.expectRevert(RevertingDecimalsToken.NoDecimals.selector);
        this.deployStables(address(usdt), address(bad), ph);
    }

    function test_stableWithoutCodeFailsAtDeploy() public {
        IPresale.Phase[3] memory ph = _phases();
        vm.expectRevert();
        this.deployStables(makeAddr("eoa"), address(usdc), ph);
        vm.expectRevert();
        this.deployStables(address(usdt), makeAddr("eoa"), ph);
    }

    function test_decimalsOf255Reverts() public {
        MockERC20 weird = new MockERC20("W", "W", 255);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.UnsupportedDecimals.selector, 255));
        this.deployStables(address(weird), address(usdc), _phases());
    }

    function test_zeroDecimalsStableBuysWithExactValue() public {
        MockERC20 zero = new MockERC20("Z", "Z", 0);
        Presale p = _deployWith(address(zero), address(usdc), MAX, end, _phases());
        zero.mint(alice, 1_000);
        vm.prank(alice);
        zero.approve(address(p), type(uint256).max);
        vm.warp(start);
        vm.prank(alice);
        p.buyWithStable(address(zero), 100, 0); // 100 whole units = 100 USD
        assertEq(p.purchased(alice), 100e18 * 1e6 / PRICE_1);
        assertEq(p.usdContributed(alice), 100e18);
        assertEq(zero.balanceOf(receiver), 100);
    }

    function test_eighteenDecimalsStableBuysWithExactValue() public {
        vm.warp(start);
        vm.prank(alice);
        presale.buyWithStable(address(usdc), 100e18, 0);
        assertEq(presale.purchased(alice), 100e18 * 1e6 / PRICE_1);
        assertEq(presale.usdContributed(alice), 100e18);
    }

    /// @dev The immutable rules: if the token changes its `decimals()` after deployment, the math does not change.
    function test_decimalsChangeAfterDeployDoesNotAlterPricing() public {
        MutableDecimalsERC20 mut = new MutableDecimalsERC20(6);
        Presale p = _deployWith(address(mut), address(usdc), MAX, end, _phases());
        mut.mint(alice, 1_000_000e18);
        vm.prank(alice);
        mut.approve(address(p), type(uint256).max);
        vm.warp(start);

        IPresale.Quote memory before_ = p.quoteStable(address(mut), 100e6);
        vm.prank(alice);
        p.buyWithStable(address(mut), 100e6, 0);
        uint256 first = p.purchased(alice);
        assertEq(first, 100e18 * 1e6 / PRICE_1);
        assertEq(before_.tokens, first);

        mut.setDecimals(18);
        IPresale.Quote memory after_ = p.quoteStable(address(mut), 100e6);
        assertEq(after_.usdValue, before_.usdValue);
        assertEq(after_.tokens, before_.tokens);
        vm.prank(alice);
        p.buyWithStable(address(mut), 100e6, 0);
        assertEq(p.purchased(alice), 2 * first);
        assertEq(p.usdContributed(alice), 200e18);

        mut.setDecimals(255); // not even an invalid one (>18) affects it
        assertEq(p.quoteStable(address(mut), 100e6).tokens, first);
    }

    /* -------------------------------------- conservation across buyers -------------------------------------- */

    function test_sumOfPurchasedEqualsTotalSoldAcrossPhasesAndAllClaimed() public {
        Presale p = _deployWith(address(usdt), address(usdc), MAX, end, _phases());
        address carol = makeAddr("carol");
        address[3] memory who = [alice, bob, carol];
        usdt.mint(carol, 10_000_000e6);
        for (uint256 i; i < 3; i++) {
            vm.prank(who[i]);
            usdt.approve(address(p), type(uint256).max);
        }
        vm.warp(start);
        vm.prank(alice);
        p.buyWithStable(address(usdt), 150_000e6, 0); // crosses phase 0 (100,000 USD) into phase 1
        vm.prank(bob);
        p.buyWithStable(address(usdt), 200_000e6, 0);
        vm.prank(carol);
        p.buyWithStable(address(usdt), 100_000e6, 0); // exactly the cost of what is left: sells out

        // the rounding down of earlier purchases left 50 token wei in phase 2: 1 wei of USDC buys them
        assertEq(p.getPhase(2).cap - p.getPhase(2).sold, 50);
        vm.startPrank(alice);
        usdc.approve(address(p), type(uint256).max);
        p.buyWithStable(address(usdc), 1, 0);
        vm.stopPrank();

        uint256 sum;
        for (uint256 i; i < 3; i++) {
            sum += p.purchased(who[i]);
        }
        assertEq(sum, p.totalSold());
        assertEq(sum, MAX);
        uint256 soldSum;
        for (uint256 i; i < 3; i++) {
            (uint256 cap,,, uint256 sold) = p.phases(i);
            assertEq(sold, cap);
            soldSum += sold;
        }
        assertEq(soldSum, MAX);

        vm.warp(end + p.MAX_CLAIM_START_DELAY() + p.VESTING_DURATION());
        for (uint256 i; i < 3; i++) {
            vm.prank(who[i]);
            p.claim();
            assertEq(p.claimed(who[i]), p.purchased(who[i]));
            assertEq(saleToken.balanceOf(who[i]), p.purchased(who[i]));
        }
        assertEq(p.totalClaimed(), MAX);
    }

    /// @dev External so that `vm.expectRevert` sees the constructor revert.
    function deployStables(address usdt_, address usdc_, IPresale.Phase[3] memory ph) external returns (Presale) {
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
}
