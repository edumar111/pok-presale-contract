// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Vm} from "forge-std/Vm.sol";
import {Presale} from "src/Presale.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Properties of the per-wallet limits and of `minTokensOut` with the real limits (10 and 5,000 USD).
/// @dev Small phases (USD 2,000, 3,000 and the rest) so that sequences cross phases by cap as well as
///      by time.
contract PresaleLimitsFuzzTest is PresaleBase {
    address[4] internal actors;

    // ghost accounting
    mapping(address => uint256) internal ghostUsd;
    mapping(address => uint256) internal ghostTokens;
    uint256 internal successes;
    uint256 internal reverts;

    function _deployMain() internal override returns (Presale) {
        IPresale.Phase[3] memory ph = _phases();
        ph[0].cap = 200_000 ether; // USD 2,000
        ph[1].cap = 200_000 ether; // USD 3,000
        ph[2].cap = MAX - 400_000 ether;
        return _deploy(address(saleToken), address(usdt), receiver, ph);
    }

    function setUp() public override {
        super.setUp();
        vm.warp(start);
        feed.set(int256(ETH_PRICE), vm.getBlockTimestamp());
        actors = [alice, bob, makeAddr("carol"), makeAddr("dave")];
        for (uint256 i; i < 4; i++) {
            usdt.mint(actors[i], 1e15);
            usdc.mint(actors[i], 1e9 ether);
            vm.deal(actors[i], 1e5 ether);
            vm.startPrank(actors[i]);
            usdt.approve(address(presale), type(uint256).max);
            usdc.approve(address(presale), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _r(uint256 seed, uint256 i, uint256 salt) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed, i, salt)));
    }

    /// @dev Target USD biased toward the edges (minimum, maximum, remaining available, ±1 unit).
    function _targetUsd(uint256 seed, uint256 i, address who) internal view returns (uint256 usd) {
        uint256 mode = _r(seed, i, 1) % 6;
        uint256 left = MAX_WALLET - presale.usdContributed(who);
        if (mode == 0) usd = MIN_BUY;
        else if (mode == 1) usd = MIN_BUY - 1e12;
        else if (mode == 2) usd = left;
        else if (mode == 3) usd = left + 1e12;
        else if (mode == 4) usd = MIN_BUY + (_r(seed, i, 2) % 300e18);
        else usd = _r(seed, i, 2) % (MAX_WALLET + 1e18);
    }

    function _expectedTokens(uint256 usd) internal view returns (uint256 tokens, bool single) {
        // only valid if the whole purchase fits in the phase that will serve it
        uint256 ph = presale.currentPhase();
        uint256 ts = vm.getBlockTimestamp();
        while (ph < 3) {
            (uint256 cap, uint256 price, uint256 endT, uint256 sold) = presale.phases(ph);
            if (sold < cap && ts < endT) {
                tokens = usd * 1e6 / price;
                single = tokens <= cap - sold;
                return (tokens, single);
            }
            ph++;
        }
    }

    struct Snap {
        uint256 used;
        uint256 bal;
        uint256 totalSold;
        uint256 phase;
        uint256 s0;
        uint256 s1;
        uint256 s2;
        uint256 recv;
    }

    function _snap(address who) internal view returns (Snap memory s) {
        s.used = presale.usdContributed(who);
        s.bal = presale.purchased(who);
        s.totalSold = presale.totalSold();
        s.phase = presale.currentPhase();
        (,,, s.s0) = presale.phases(0);
        (,,, s.s1) = presale.phases(1);
        (,,, s.s2) = presale.phases(2);
        s.recv = receiver.balance + usdt.balanceOf(receiver) + usdc.balanceOf(receiver);
    }

    function _assertSame(Snap memory a, Snap memory b) internal pure {
        assertEq(a.used, b.used, "usdContributed changed");
        assertEq(a.bal, b.bal, "balance changed");
        assertEq(a.totalSold, b.totalSold, "totalSold changed");
        assertEq(a.phase, b.phase, "phase changed");
        assertEq(a.s0, b.s0, "sold0 changed");
        assertEq(a.s1, b.s1, "sold1 changed");
        assertEq(a.s2, b.s2, "sold2 changed");
        assertEq(a.recv, b.recv, "receiver changed");
    }

    function _isExpectedRevert(bytes4 sel) internal pure returns (bool) {
        return sel == IPresaleErrors.BelowMinBuy.selector || sel == IPresaleErrors.WalletLimitExceeded.selector
            || sel == IPresaleErrors.InsufficientTokensOut.selector || sel == IPresaleErrors.SoldOut.selector
            || sel == IPresaleErrors.AmountTooSmall.selector;
    }

    struct Op {
        address who;
        uint256 kind;
        uint256 value;
        uint256 expectedUsd;
        uint256 minOut;
        uint256 expTokens;
        bool single;
        uint256 mode;
    }

    /// @dev Prepares a random operation: applies time jumps and ETH price and computes everything outside the contract.
    function _prepare(uint256 seed, uint256 i) internal returns (Op memory op) {
        op.who = actors[_r(seed, i, 0) % 4];
        op.kind = _r(seed, i, 3) % 3; // 0 USDT, 1 USDC, 2 ETH
        uint256 usd = _targetUsd(seed, i, op.who);

        // time jumps (may expire phases) and variable ETH price (includes odd values)
        if (_r(seed, i, 4) % 4 == 0) {
            uint256 t = vm.getBlockTimestamp() + _r(seed, i, 5) % 700;
            vm.warp(t > end ? end : t);
        }
        uint256[6] memory prices = [uint256(1e8), 7e8, 2000e8, 2000e8 + 1, 123_456_789_123, 5e12];
        uint256 p8 = prices[_r(seed, i, 6) % 6];
        feed.set(int256(p8), vm.getBlockTimestamp());

        bool tweak = _r(seed, i, 7) % 3 == 0;
        if (op.kind == 0) {
            op.value = usd / 1e12 + (tweak ? 1 : 0);
            op.expectedUsd = op.value * 1e12;
        } else if (op.kind == 1) {
            op.value = usd + (tweak ? 1 : 0);
            op.expectedUsd = op.value;
        } else {
            uint256 p18 = p8 * 1e10;
            op.value = (usd * 1e18 + p18 - 1) / p18; // ceil
            if (tweak && op.value > 0) op.value -= 1;
            op.expectedUsd = op.value * p18 / 1e18;
        }

        (op.expTokens, op.single) = _expectedTokens(op.expectedUsd);
        op.mode = _r(seed, i, 8) % 4;
        if (op.mode == 1 && op.single) op.minOut = op.expTokens;
        else if (op.mode == 2 && op.single) op.minOut = op.expTokens + 1;
        else if (op.mode == 3) op.minOut = _r(seed, i, 9) % (op.expTokens * 2 + 1);
    }

    function _step(uint256 seed, uint256 i) internal {
        Op memory op = _prepare(seed, i);
        if (op.value == 0) return;

        Snap memory before = _snap(op.who);
        bool ok = _buy(op.who, op.kind, op.value, op.minOut);
        Snap memory afterS = _snap(op.who);

        if (ok) {
            successes++;
            assertGe(op.expectedUsd, MIN_BUY, "successful purchase below the minimum");
            uint256 got = afterS.bal - before.bal;
            assertGe(got, op.minOut, "tokens < minTokensOut");
            assertEq(afterS.used - before.used, op.expectedUsd, "counted usd != expected usd");
            assertEq(afterS.totalSold - before.totalSold, got, "totalSold != tokens");
            ghostUsd[op.who] += op.expectedUsd;
            ghostTokens[op.who] += got;
            if (op.single) assertEq(got, op.expTokens, "single-phase tokens");
        } else {
            reverts++;
            _assertSame(before, afterS);
        }
        assertLe(afterS.used, MAX_WALLET, "exceeded the maximum");
    }

    function _buy(address who, uint256 kind, uint256 value, uint256 minOut) internal returns (bool ok) {
        vm.startPrank(who);
        if (kind == 2) {
            try presale.buyWithEther{value: value}(minOut) {
                ok = true;
            } catch (bytes memory err) {
                _checkRevert(err);
            }
        } else {
            try presale.buyWithStable(kind == 0 ? address(usdt) : address(usdc), value, minOut) {
                ok = true;
            } catch (bytes memory err) {
                _checkRevert(err);
            }
        }
        vm.stopPrank();
    }

    function _checkRevert(bytes memory err) internal pure {
        assertTrue(_isExpectedRevert(bytes4(err)), "unexpected revert");
    }

    function testFuzz_walletLimitAndAccounting(uint256 seed, uint256 n) public {
        n = bound(n, 1, 60);
        vm.recordLogs();
        for (uint256 i; i < n; i++) {
            _step(seed, i);
        }

        // usdContributed == sum of successful usdValue == sum of the `usd` fields of the TokenBuy events
        uint256[4] memory evUsd;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = IPresale.TokenBuy.selector;
        for (uint256 k; k < logs.length; k++) {
            if (logs[k].emitter != address(presale) || logs[k].topics[0] != topic) continue;
            address user = address(uint160(uint256(logs[k].topics[1])));
            (, uint256 usd,,) = abi.decode(logs[k].data, (uint256, uint256, uint256, uint256));
            for (uint256 a; a < 4; a++) {
                if (actors[a] == user) evUsd[a] += usd;
            }
        }
        uint256 sumBal;
        for (uint256 a; a < 4; a++) {
            address u = actors[a];
            assertEq(presale.usdContributed(u), ghostUsd[u], "usdContributed != sum of purchases");
            assertEq(presale.usdContributed(u), evUsd[a], "usdContributed != sum of events");
            assertEq(presale.purchased(u), ghostTokens[u], "tokens != sum of purchases");
            assertLe(presale.usdContributed(u), MAX_WALLET);
            sumBal += presale.purchased(u);
        }
        assertEq(sumBal, presale.totalSold(), "conservacion");
    }

    /// @dev A single purchase in phase 1: with `minTokensOut` = tokens computed outside it passes; with +1 it reverts.
    function testFuzz_minTokensOutExactSinglePhase(uint256 usdSeed, uint256 priceSeed, bool viaEther) public {
        // fits in phase 1 (USD 2,000), with slack for ETH rounding
        uint256 usd = bound(usdSeed, MIN_BUY, 1_999e18);
        uint256 value;
        uint256 usdValue;
        if (viaEther) {
            uint256 p8 = bound(priceSeed, 1e8, 1e11);
            feed.set(int256(p8), vm.getBlockTimestamp());
            uint256 p18 = p8 * 1e10;
            value = (usd * 1e18 + p18 - 1) / p18;
            usdValue = value * p18 / 1e18;
        } else {
            value = usd / 1e12;
            usdValue = value * 1e12;
        }
        assertGe(usdValue, MIN_BUY);
        uint256 expected = usdValue * 1e6 / PRICE_1;

        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.InsufficientTokensOut.selector, expected, expected + 1));
        if (viaEther) presale.buyWithEther{value: value}(expected + 1);
        else presale.buyWithStable(address(usdt), value, expected + 1);
        assertEq(presale.totalSold(), 0);

        if (viaEther) presale.buyWithEther{value: value}(expected);
        else presale.buyWithStable(address(usdt), value, expected);
        vm.stopPrank();
        assertEq(presale.purchased(alice), expected);
        assertEq(presale.usdContributed(alice), usdValue);
    }

    /// @dev The sequence is not empty: with a fixed seed there are successful purchases and reverts.
    function test_sequenceExercisesBothOutcomes() public {
        for (uint256 i; i < 40; i++) {
            _step(1, i);
        }
        assertGe(successes, 5, "too few successful purchases");
        assertGe(reverts, 5, "too few reverts");
    }
}
