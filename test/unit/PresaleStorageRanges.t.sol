// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Anti-truncation of the packed storage: the project values (`docs/TOKENOMICS.md`) are stored
///         and read back identical, each type's maximum is accepted, one more reverts with its error and a purchase
///         that exhausts all three phases leaves `sold == cap`.
contract PresaleStorageRangesTest is PresaleBase {
    uint256 internal constant MAX_CAP = type(uint96).max;
    uint256 internal constant MAX_PRICE = type(uint32).max;
    uint256 internal constant MAX_END_TIME = type(uint32).max;

    /* --------------------- exact project values (docs/TOKENOMICS.md, section 4) ---------------------- */

    function test_projectPhaseValuesRoundTrip() public view {
        uint256[3] memory prices = [PRICE_1, PRICE_2, PRICE_3];
        for (uint256 i; i < 3; i++) {
            (uint256 cap, uint256 price, uint256 endTime, uint256 sold) = presale.phases(i);
            assertEq(cap, 10_000_000 ether);
            assertEq(price, prices[i]);
            assertEq(endTime, start + 1000 * (i + 1));
            assertEq(sold, 0);

            IPresale.Phase memory ph = presale.getPhase(i);
            assertEq(ph.cap, cap);
            assertEq(ph.price, price);
            assertEq(ph.endTime, endTime);
            assertEq(ph.sold, sold);
        }
        IPresale.SaleStatus memory st = presale.saleStatus();
        assertEq(st.phases[2].price, PRICE_3);
        assertEq(st.phases[2].endTime, start + 3000);
    }

    function test_projectPositionValuesRoundTrip() public {
        vm.warp(start);
        _buyUsdt(alice, 50e6); // 50 USD at 0.010 = 5,000 POK
        assertEq(presale.purchased(alice), 5_000 ether);
        assertEq(presale.claimed(alice), 0);
        assertEq(presale.getPhase(0).sold, 5_000 ether);
        assertEq(presale.userInfo(alice).purchased, 5_000 ether);

        vm.warp(end + presale.MAX_CLAIM_START_DELAY());
        vm.prank(alice);
        presale.claim();
        assertEq(presale.claimed(alice), 1_000 ether); // 20% at TGE
        assertEq(presale.purchased(alice), 5_000 ether);
        assertEq(presale.userInfo(alice).claimed, 1_000 ether);
    }

    /// @dev The `docs/TOKENOMICS.md` values are far below the maximum of each type (wide margin).
    function test_projectValuesAreFarBelowTypeMaxima() public pure {
        assertLt(10_000_000 ether * 3, MAX_CAP / 1000);
        assertLt(PRICE_3, MAX_PRICE / 1000);
    }

    /* -------------------------- maximum accepted, maximum + 1 rejected --------------------------- */

    function test_phaseCapAtTypeMaxIsAccepted() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = MAX_CAP;
        Presale p = _deployCustom(MAX_CAP + 2 * PHASE_CAP, end, ph);
        (uint256 cap,,,) = p.phases(0);
        assertEq(cap, MAX_CAP);
    }

    function test_phaseCapOverTypeMaxReverts() public {
        for (uint256 i; i < 3; i++) {
            IPresale.Phase[3] memory ph = _phases();
            ph[i].cap = MAX_CAP + 1;
            uint256 maxSelling = ph[0].cap + ph[1].cap + ph[2].cap;
            vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PhaseCapTooLarge.selector, i, MAX_CAP + 1, MAX_CAP));
            _deployCustom(maxSelling, end, ph);
        }
    }

    function test_phasePriceAtTypeMaxIsAccepted() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[1].price = MAX_PRICE;
        Presale p = _deployCustom(MAX, end, ph);
        (, uint256 price,,) = p.phases(1);
        assertEq(price, MAX_PRICE);
    }

    function test_phasePriceOverTypeMaxReverts() public {
        for (uint256 i; i < 3; i++) {
            IPresale.Phase[3] memory ph = _phases();
            ph[i].price = MAX_PRICE + 1;
            vm.expectRevert(
                abi.encodeWithSelector(IPresaleErrors.PhasePriceTooLarge.selector, i, MAX_PRICE + 1, MAX_PRICE)
            );
            _deployCustom(MAX, end, ph);
        }
    }

    function test_phaseEndTimeAtTypeMaxIsAccepted() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[2].endTime = MAX_END_TIME;
        Presale p = _deployCustom(MAX, MAX_END_TIME, ph);
        (,, uint256 endTime,) = p.phases(2);
        assertEq(endTime, MAX_END_TIME);
    }

    function test_phaseEndTimeOverTypeMaxReverts() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[2].endTime = MAX_END_TIME + 1;
        vm.expectRevert(
            abi.encodeWithSelector(IPresaleErrors.PhaseEndTimeTooLarge.selector, 2, MAX_END_TIME + 1, MAX_END_TIME)
        );
        _deployCustom(MAX, MAX_END_TIME + 1, ph);
    }

    /// @dev With values that were already accepted, the errors remain the same as before (check order).
    function test_existingPhaseErrorsKeepPrecedence() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = 0;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ZeroCap.selector, 0));
        _deployCustom(MAX, end, ph);

        ph = _phases();
        ph[1].price = 0;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ZeroPrice.selector, 1));
        _deployCustom(MAX, end, ph);

        ph = _phases();
        ph[1].endTime = ph[0].endTime;
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.PhasesNotOrdered.selector, 1));
        _deployCustom(MAX, end, ph);
    }

    /* ------------------------- purchases without truncation -------------------------- */

    /// @dev A phase with the type's maximum cap sells out entirely: `sold`, `purchased`, `totalSold` do not truncate.
    function test_buyFillsPhaseWithMaxTypeCapWithoutTruncating() public {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = MAX_CAP;
        ph[0].price = 1; // USD 0.000001 per token: filling the cap costs about 79,228 USD
        uint256 maxSelling = MAX_CAP + 2 * PHASE_CAP;
        Presale p = _deployCustom(maxSelling, end, ph);
        saleToken.mint(address(p), maxSelling);
        vm.prank(alice);
        usdc.approve(address(p), type(uint256).max);
        vm.warp(start);

        uint256 usd = (MAX_CAP * 1 + 1e6 - 1) / 1e6; // cost of the whole cap, rounded up
        vm.prank(alice);
        p.buyWithStable(address(usdc), usd, 0);

        (uint256 cap,,, uint256 sold) = p.phases(0);
        assertEq(sold, cap);
        assertEq(sold, MAX_CAP);
        assertEq(p.purchased(alice), MAX_CAP);
        assertEq(p.totalSold(), MAX_CAP);
    }

    /// @dev A purchase that exhausts all three phases leaves `sold == cap` in each and `totalSold == maxSellingAmount`.
    function test_buyExhaustingAllPhasesLeavesSoldEqualCap() public {
        Presale p = _deployNoLimits(address(saleToken), address(usdt), receiver, _phases());
        saleToken.mint(address(p), MAX);
        vm.prank(bob);
        usdt.approve(address(p), type(uint256).max);
        vm.warp(start);

        // 100,000 + 150,000 + 200,000 USD at 0.010 / 0.015 / 0.020
        vm.prank(bob);
        p.buyWithStable(address(usdt), 450_000e6, 0);

        for (uint256 i; i < 3; i++) {
            (uint256 cap,,, uint256 sold) = p.phases(i);
            assertEq(sold, cap);
            assertEq(sold, PHASE_CAP);
        }
        assertEq(p.totalSold(), MAX);
        assertEq(p.purchased(bob), MAX);
        assertEq(p.currentPhase(), 2);

        vm.prank(bob);
        vm.expectRevert(IPresaleErrors.SoldOut.selector);
        p.buyWithStable(address(usdt), 10e6, 0);
    }

    /* ----------------------------------- fuzz ----------------------------------- */

    /// @dev Round trip: any value within range is read back exactly as stored.
    function testFuzz_phaseValuesRoundTrip(uint256 capSeed, uint256 priceSeed, uint256 endSeed) public {
        uint256 cap = bound(capSeed, 1, MAX_CAP);
        uint256 price = bound(priceSeed, 1, MAX_PRICE);
        uint256 lastEnd = bound(endSeed, start + 2001, MAX_END_TIME);
        IPresale.Phase[3] memory ph = _phases();
        ph[1].cap = cap;
        ph[1].price = price;
        ph[2].endTime = lastEnd;
        Presale p = _deployCustom(ph[0].cap + cap + ph[2].cap, lastEnd, ph);

        (uint256 c, uint256 pr, uint256 e, uint256 s) = p.phases(1);
        assertEq(c, cap);
        assertEq(pr, price);
        assertEq(e, ph[1].endTime);
        assertEq(s, 0);
        (,, uint256 e2,) = p.phases(2);
        assertEq(e2, lastEnd);
    }

    function _deployCustom(uint256 maxSelling_, uint256 endingTime_, IPresale.Phase[3] memory ph)
        internal
        returns (Presale)
    {
        return new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(feed),
            maxSelling_,
            start,
            endingTime_,
            IPresale.BuyLimits(1, type(uint256).max),
            ph
        );
    }
}
