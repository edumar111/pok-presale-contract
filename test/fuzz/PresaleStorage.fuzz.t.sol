// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Fuzz of the packed storage: random phase configurations within the range of each
///         type, random purchases (6-dec USDT, 18-dec USDC and ETH) and claims with time jumps, against
///         a ghost model independent of the contract. Bounded only with `bound()`.
contract PresaleStorageFuzzTest is PresaleBase {
    uint256 internal constant MAX_CAP = type(uint96).max;
    uint256 internal constant MAX_PRICE = type(uint32).max;
    uint256 internal constant MAX_END = type(uint32).max;
    uint256 internal constant BUYS = 8;

    address internal carol = makeAddr("carol");
    address[3] internal actors;

    // expected configuration and ghost model
    uint256[3] internal cfgCap;
    uint256[3] internal cfgPrice;
    uint256[3] internal cfgEnd;
    uint256[3] internal gSold;
    uint256[3] internal gPurchased;
    uint256 internal gTotal;
    uint256 internal endingTime;

    Presale internal p;

    function _h(uint256 seed, uint256 i) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed, i)));
    }

    function _deployConfigured(uint256 capSeed, uint256 priceSeed, uint256 endSeed) internal {
        IPresale.Phase[3] memory ph;
        uint256 prevEnd = start;
        uint256 capSum;
        for (uint256 i; i < 3; i++) {
            // half of the cases use small ranges so that purchases cross phases
            uint256 hc = _h(capSeed, i);
            cfgCap[i] = hc % 2 == 0 ? bound(hc >> 1, 1, MAX_CAP) : bound(hc >> 1, 1, 1e24);
            uint256 hp = _h(priceSeed, i);
            cfgPrice[i] = hp % 2 == 0 ? bound(hp >> 1, 1, MAX_PRICE) : bound(hp >> 1, 1, 1e5);
            uint256 he = _h(endSeed, i);
            uint256 g = bound(he, 1, MAX_END - (2 - i) - prevEnd);
            g = g >> ((he >> 200) % 31);
            if (g == 0) g = 1;
            cfgEnd[i] = prevEnd + g;
            prevEnd = cfgEnd[i];
            capSum += cfgCap[i];
            ph[i] = IPresale.Phase(cfgCap[i], cfgPrice[i], cfgEnd[i], 0);
        }
        endingTime = prevEnd;
        p = new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(feed),
            capSum,
            start,
            endingTime,
            IPresale.BuyLimits(1, type(uint256).max),
            ph
        );
        saleToken.mint(address(p), capSum);

        actors = [alice, bob, carol];
        for (uint256 i; i < 3; i++) {
            usdt.mint(actors[i], 1e40);
            usdc.mint(actors[i], 1e40);
            // 1e45 wei: with the ETH price at minimum and caps and prices at maximum, one send exceeds 1e30.
            vm.deal(actors[i], 1e45);
            vm.startPrank(actors[i]);
            usdt.approve(address(p), type(uint256).max);
            usdc.approve(address(p), type(uint256).max);
            vm.stopPrank();
        }
    }

    /// @dev Allocation model, written apart from the implementation: walks the phases in order, skips the full or
    ///      expired ones and rounds up the cost of the exhausted cap.
    function _modelBuy(uint256 usd, uint256 ts, uint256 who) internal returns (uint256 tokens) {
        uint256 rem = usd;
        for (uint256 i; i < 3 && rem != 0; i++) {
            if (gSold[i] >= cfgCap[i] || ts >= cfgEnd[i]) continue;
            uint256 avail = cfgCap[i] - gSold[i];
            uint256 wanted = rem * 1e6 / cfgPrice[i];
            if (wanted <= avail) {
                gSold[i] += wanted;
                tokens += wanted;
                rem = 0;
            } else {
                gSold[i] = cfgCap[i];
                tokens += avail;
                uint256 cost = (avail * cfgPrice[i] + 1e6 - 1) / 1e6;
                rem = cost >= rem ? 0 : rem - cost;
            }
        }
        gTotal += tokens;
        gPurchased[who] += tokens;
    }

    function _checkStorage() internal view {
        uint256 soldSum;
        uint256 purchasedSum;
        for (uint256 i; i < 3; i++) {
            (uint256 cap, uint256 price, uint256 endTime, uint256 sold) = p.phases(i);
            assertEq(cap, cfgCap[i], "cap");
            assertEq(price, cfgPrice[i], "price");
            assertEq(endTime, cfgEnd[i], "endTime");
            assertEq(sold, gSold[i], "sold != model");
            assertLe(sold, cap, "sold > cap");
            IPresale.Phase memory ph = p.getPhase(i);
            assertEq(ph.cap, cap);
            assertEq(ph.price, price);
            assertEq(ph.endTime, endTime);
            assertEq(ph.sold, sold);
            soldSum += sold;
            purchasedSum += gPurchased[i];
        }
        IPresale.SaleStatus memory st = p.saleStatus();
        for (uint256 i; i < 3; i++) {
            assertEq(st.phases[i].sold, gSold[i]);
            assertEq(st.phases[i].cap, cfgCap[i]);
        }
        assertEq(soldSum, p.totalSold(), "sum(sold) != totalSold");
        assertEq(gTotal, p.totalSold(), "model != totalSold");
        uint256 sum;
        for (uint256 i; i < 3; i++) {
            assertEq(p.purchased(actors[i]), gPurchased[i], "purchased != model");
            assertEq(p.userInfo(actors[i]).purchased, gPurchased[i]);
            sum += p.purchased(actors[i]);
        }
        assertEq(sum, p.totalSold(), "sum(purchased) != totalSold");
        assertLe(p.totalSold(), p.maxSellingAmount());
        assertEq(purchasedSum, sum);
    }

    function testFuzz_randomConfigAndBuysKeepPackedStorageConsistent(
        uint256 capSeed,
        uint256 priceSeed,
        uint256 endSeed,
        uint256 buySeed
    ) public {
        _deployConfigured(capSeed, priceSeed, endSeed);
        _checkStorage();

        uint256 totalCost;
        for (uint256 i; i < 3; i++) {
            totalCost += (cfgCap[i] * cfgPrice[i] + 1e6 - 1) / 1e6;
        }

        uint256 ts = start;
        for (uint256 k; k < BUYS; k++) {
            uint256 h = _h(buySeed, k);
            // time advances up to a third of what is left of the sale
            ts += bound(h, 0, (endingTime - ts) / 3);
            vm.warp(ts);
            feed.set(int256(bound(h >> 8, 1e6, 1e12)), ts);

            uint256 usd = bound(h >> 16, 1, totalCost + 1);
            usd = usd >> ((h >> 100) % 100);
            if (usd == 0) usd = 1;
            uint256 who = (h >> 120) % 3;
            uint256 kind = (h >> 130) % 3;

            IPresale.Quote memory q;
            uint256 amount;
            if (kind == 0) {
                amount = usd / 1e12 == 0 ? 1 : usd / 1e12;
                q = p.quoteStable(address(usdt), amount);
                assertEq(q.usdValue, amount * 1e12);
            } else if (kind == 1) {
                amount = usd;
                q = p.quoteStable(address(usdc), amount);
                assertEq(q.usdValue, amount);
            } else {
                (, int256 px,,,) = feed.latestRoundData();
                amount = usd * 1e18 / (uint256(px) * 1e10);
                if (amount == 0) amount = 1;
                q = p.quoteEther(amount);
                assertEq(q.usdValue, amount * uint256(px) * 1e10 / 1e18);
            }

            vm.startPrank(actors[who]);
            if (q.status == IPresale.QuoteStatus.Ok) {
                uint256 expected = _modelBuy(q.usdValue, ts, who);
                assertEq(q.tokens, expected, "quote != model");
                if (kind == 0) p.buyWithStable(address(usdt), amount, expected);
                else if (kind == 1) p.buyWithStable(address(usdc), amount, expected);
                else p.buyWithEther{value: amount}(expected);
            } else if (q.usdValue == 0) {
                // the minimum per purchase (1) is checked before the allocation; only happens with ETH
                assertEq(kind, 2);
                vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.BelowMinBuy.selector, 0, 1));
                p.buyWithEther{value: amount}(0);
            } else if (q.status == IPresale.QuoteStatus.SoldOut) {
                vm.expectRevert(IPresaleErrors.SoldOut.selector);
                if (kind == 0) p.buyWithStable(address(usdt), amount, 0);
                else if (kind == 1) p.buyWithStable(address(usdc), amount, 0);
                else p.buyWithEther{value: amount}(0);
            } else {
                assertEq(uint8(q.status), uint8(IPresale.QuoteStatus.AmountTooSmall));
                vm.expectRevert(IPresaleErrors.AmountTooSmall.selector);
                if (kind == 0) p.buyWithStable(address(usdt), amount, 0);
                else if (kind == 1) p.buyWithStable(address(usdc), amount, 0);
                else p.buyWithEther{value: amount}(0);
            }
            vm.stopPrank();
            _checkStorage();
        }

        _claimWithTimeJumps(buySeed);
    }

    /// @dev `claimed <= purchased` and monotonic with time jumps; in the end exactly the purchased amount was claimed.
    function _claimWithTimeJumps(uint256 seed) internal {
        uint256 t0 = endingTime + p.MAX_CLAIM_START_DELAY();
        uint256 ts = t0;
        uint256[3] memory prevClaimed;
        for (uint256 j; j < 5; j++) {
            ts += bound(_h(seed, 1000 + j), 0, p.VESTING_DURATION() / 4);
            vm.warp(ts);
            for (uint256 i; i < 3; i++) {
                address a = actors[i];
                if (p.claimable(a) != 0) {
                    vm.prank(a);
                    p.claim();
                }
                uint256 c = p.claimed(a);
                assertLe(c, p.purchased(a), "claimed > purchased");
                assertGe(c, prevClaimed[i], "claimed decreases");
                assertEq(saleToken.balanceOf(a), c, "balance != claimed");
                prevClaimed[i] = c;
            }
        }
        vm.warp(t0 + p.VESTING_DURATION());
        uint256 claimedSum;
        for (uint256 i; i < 3; i++) {
            address a = actors[i];
            if (p.claimable(a) != 0) {
                vm.prank(a);
                p.claim();
            } else {
                vm.prank(a);
                vm.expectRevert(IPresaleErrors.NothingToClaim.selector);
                p.claim();
            }
            assertEq(p.claimed(a), p.purchased(a), "the exact purchased amount was not claimed");
            assertEq(p.userInfo(a).claimed, p.purchased(a));
            claimedSum += p.claimed(a);
        }
        assertEq(claimedSum, p.totalSold());
        assertEq(p.totalClaimed(), p.totalSold());
    }

    /// @dev Regression (CI counterexample): 1 wei with ETH below 1 USD is worth 0 USD.
    function test_etherWorthZeroUsdRevertsBelowMin() public {
        testFuzz_randomConfigAndBuysKeepPackedStorageConsistent(31, 0, 196, 986596712175537850959562474273362);
    }
}
