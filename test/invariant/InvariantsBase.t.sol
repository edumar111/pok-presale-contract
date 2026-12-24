// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {console} from "forge-std/console.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {PresaleBase} from "test/unit/PresaleBase.t.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {PresaleHandler} from "test/invariant/handlers/PresaleHandler.sol";
import {PokToken} from "src/PokToken.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {MockAggregator} from "test/mocks/MockAggregator.sol";

/// @notice Base of the invariant suites: the seven invariants over the `Presale` with the
///         real `PokToken` (fixed supply, no mint) and a four-actor handler that buys with USDT (6 dec.),
///         USDC (18 dec.) and ETH, claims, advances time and runs owner actions. Each suite decides the
///         deployment (with or without per-wallet limit) and the purchase bounds.
abstract contract InvariantsBase is StdInvariant, PresaleBase {
    uint256 internal constant POK_SUPPLY = 100_000_000 ether;

    PokToken internal pok;
    PresaleHandler internal handler;
    address[] internal actorList;

    function setUp() public override {
        vm.warp(1_000_000);
        start = vm.getBlockTimestamp() + 100;
        end = start + 5000;

        usdt = new MockERC20("USDT", "USDT", 6);
        usdc = new MockERC20("USDC", "USDC", 18);
        feed = new MockAggregator(int256(ETH_PRICE));

        // the presale is deployed right after the token: its address is precomputed to distribute the cap to it
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        address[] memory recipients = new address[](2);
        uint256[] memory amounts = new uint256[](2);
        recipients[0] = predicted;
        amounts[0] = MAX;
        recipients[1] = makeAddr("treasury");
        amounts[1] = POK_SUPPLY - MAX;
        pok = new PokToken(recipients, amounts);
        presale = _deployPresale(address(pok), address(usdt), receiver, _phases());
        assertEq(address(presale), predicted);

        actorList.push(alice);
        actorList.push(bob);
        actorList.push(makeAddr("carol"));
        actorList.push(makeAddr("dave"));
        for (uint256 i; i < actorList.length; i++) {
            usdt.mint(actorList[i], 100_000_000e6);
            vm.prank(actorList[i]);
            usdt.approve(address(presale), type(uint256).max);
        }

        handler = new PresaleHandler(presale, pok, usdt, owner, actorList, _buyBounds());
        vm.warp(start);
        targetContract(address(handler));
        // with the real `PokToken` there is no `mint`: `donate` would always revert and waste calls
        bytes4[] memory excluded = new bytes4[](1);
        excluded[0] = PresaleHandler.donate.selector;
        excludeSelector(FuzzSelector({addr: address(handler), selectors: excluded}));
    }

    /// @dev Presale deployment of each suite.
    function _deployPresale(address token, address usdt_, address receiver_, IPresale.Phase[3] memory ph)
        internal
        virtual
        returns (Presale);

    /// @dev Upper bounds of the random purchases of each suite.
    function _buyBounds() internal pure virtual returns (PresaleHandler.BuyBounds memory);

    // ---------------------------------------------------------------------------------------------
    // Invariants
    // ---------------------------------------------------------------------------------------------

    /// @dev I1: the sum of the amounts purchased per user is `totalSold`, and matches what was seen in the events.
    function invariant_I1_sumPurchasedEqualsTotalSold() public view {
        uint256 sum;
        uint256 ghostSum;
        for (uint256 i; i < actorList.length; i++) {
            sum += presale.purchased(actorList[i]);
            ghostSum += handler.ghostPurchased(actorList[i]);
        }
        assertEq(sum, presale.totalSold(), "I1: sum(purchased) != totalSold");
        assertEq(ghostSum, presale.totalSold(), "I1: TokenBuy events != totalSold");
        assertEq(handler.ghostTotalPurchased(), presale.totalSold(), "I1: ghost total != totalSold");
    }

    /// @dev I2: never sells more than the cap, neither per phase nor in total.
    function invariant_I2_totalSoldWithinCap() public view {
        assertLe(presale.totalSold(), presale.maxSellingAmount(), "I2: totalSold > maxSellingAmount");
        uint256 phaseSum;
        for (uint256 i; i < presale.PHASES_COUNT(); i++) {
            (uint256 cap,,, uint256 sold) = presale.phases(i);
            assertLe(sold, cap, "I2: phase above its cap");
            phaseSum += sold;
        }
        assertEq(phaseSum, presale.totalSold(), "I2: sum of phases != totalSold");
    }

    /// @dev I3: what is owed to buyers is always backed by the presale's POK balance.
    function invariant_I3_balanceCoversOwed() public view {
        assertGe(pok.balanceOf(address(presale)), presale.totalSold() - presale.totalClaimed(), "I3: balance < owed");
    }

    /// @dev I4: nobody claims more than they bought; the claimed amount matches the balance received.
    function invariant_I4_claimedNeverExceedsPurchased() public view {
        uint256 claimedSum;
        for (uint256 i; i < actorList.length; i++) {
            address a = actorList[i];
            assertLe(presale.claimed(a), presale.purchased(a), "I4: claimed > purchased");
            assertEq(presale.claimed(a), handler.ghostClaimed(a), "I4: claimed != balance received");
            assertEq(pok.balanceOf(a), handler.ghostClaimed(a), "I4: POK balance != claimed");
            claimedSum += presale.claimed(a);
        }
        assertEq(claimedSum, presale.totalClaimed(), "I4: sum(claimed) != totalClaimed");
        assertEq(handler.ghostTotalClaimed(), presale.totalClaimed(), "I4: ghost total != totalClaimed");
    }

    /// @dev I5: the current phase never drops below the maximum seen by the handler after each action.
    function invariant_I5_phaseNeverDecreases() public view {
        assertGe(presale.currentPhase(), handler.ghostMaxPhase(), "I5: currentPhase decreased");
    }

    /// @dev I6: the POK supply is constant (no mint or burn).
    function invariant_I6_totalSupplyConstant() public view {
        assertEq(pok.totalSupply(), POK_SUPPLY, "I6: supply changed");
    }

    /// @dev I7: the presale never holds ETH or stables (funds go straight to the receiver).
    function invariant_I7_presaleHoldsNoFunds() public view {
        assertEq(address(presale).balance, 0, "I7: ETH held");
        assertEq(usdt.balanceOf(address(presale)), 0, "I7: USDT held");
        assertEq(usdc.balanceOf(address(presale)), 0, "I7: USDC held");
    }

    /// @dev Shown with -vv: successes versus reverts per action and phase/vesting coverage of the last sequence.
    function afterInvariant() public view {
        console.log("buyUsdt ok/revert", handler.ok("buy"), handler.reverted("buy"));
        console.log("buyUsdc ok/revert", handler.ok("buyUsdc"), handler.reverted("buyUsdc"));
        console.log("buyEth ok/revert", handler.ok("buyEth"), handler.reverted("buyEth"));
        console.log("claim ok/revert", handler.ok("claim"), handler.reverted("claim"));
        console.log("claims during/after vesting", handler.claimsDuringVesting(), handler.claimsAfterVesting());
        console.log("warp ok / warpToPhase ok", handler.ok("warp"), handler.ok("warpToPhase"));
        console.log("phases reached 1/2/3", handler.reachedPhase(0), handler.reachedPhase(1), handler.reachedPhase(2));
        console.log("phases filled by cap / sold out", handler.phasesFilledByCap(), handler.soldOut());
        console.log("withdrawUnsold ok/revert", handler.ok("withdrawUnsold"), handler.reverted("withdrawUnsold"));
        console.log("setClaimStart ok/revert", handler.ok("setClaimStart"), handler.reverted("setClaimStart"));
        console.log("blacklist ok, pause ok", handler.ok("blacklist"), handler.ok("pause"));
    }
}
