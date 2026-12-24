// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {CommonBase} from "forge-std/Base.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {Vm} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";

// Upper bounds with real limits: max purchase per wallet is USD 5,000 (docs/TOKENOMICS.md; `PresaleBase.MAX_WALLET`).
uint256 constant STABLE_MAX_LIMITED = 5_000e6; // USD 5,000
uint256 constant USDC_MAX_LIMITED = 600e18; // USD 600: handler's own bound, several purchases fit within the limit
uint256 constant ETH_MAX_LIMITED = 0.3 ether; // USD 600 with ETH = USD 2,000 (`PresaleBase.ETH_PRICE`)

// Bounds of the suite without per-wallet limit: a purchase can fill a whole phase (the largest, phase 3,
// costs USD 200,000 = 10M POK at USD 0.020; `PresaleBase.PHASE_CAP` and `PRICE_3`).
uint256 constant STABLE_MAX_UNLIMITED = 200_000e6;
uint256 constant USDC_MAX_UNLIMITED = 200_000e18;
uint256 constant ETH_MAX_UNLIMITED = 100 ether; // USD 200,000 with ETH = USD 2,000

/// @notice `Presale` handler: purchases (USDT, USDC and ETH), claims, pause, blacklist, owner withdrawals and
///         time advance. Keeps ghost variables per user and counters of successful calls.
///         Purchased tokens are read from the `TokenBuy` event and claimed ones from the balance received, never from
///         the storage that is compared afterwards.
contract PresaleHandler is CommonBase, StdUtils {
    // Purchase minimums: USD 10 (docs/TOKENOMICS.md; `PresaleBase.MIN_BUY`) in each payment method.
    uint256 internal constant STABLE_MIN = 10e6; // USDT, 6 decimals
    uint256 internal constant USDC_MIN = 10e18; // mock USDC, 18 decimals
    uint256 internal constant ETH_MIN = 0.005 ether; // USD 10 with `PresaleBase.ETH_PRICE` = USD 2,000

    /// @dev Upper bounds of each random purchase (the minimums are the project's).
    struct BuyBounds {
        uint256 stableMax;
        uint256 usdcMax;
        uint256 ethMax;
    }

    BuyBounds public bounds;

    Presale public immutable presale;
    IERC20 public immutable saleToken;
    MockERC20 public immutable usdt;
    address public immutable owner;

    address[] public actors;

    mapping(address => uint256) public ghostPurchased;
    mapping(address => uint256) public ghostClaimed;
    uint256 public ghostOwnerWithdrawn;
    /// @dev Effective TGE seen on the first successful claim (I8: does not change afterwards). 0 = nobody has claimed.
    uint256 public ghostFirstClaimTge;
    /// @dev How many successful claims happened with the TGE set by the owner and how many with the automatic one.
    uint256 public claimsWithFixedTge;
    uint256 public claimsWithAutoTge;

    /// @dev Ghost totals (sum of what was observed, not of the presale storage).
    uint256 public ghostTotalPurchased;
    uint256 public ghostTotalClaimed;
    /// @dev Maximum phase seen in `currentPhase` after each action (I5) and which phases were reached.
    uint256 public ghostMaxPhase;
    mapping(uint256 => bool) public reachedPhase;
    /// @dev Phases whose cap was fully filled (by purchases, not by time) and whether `maxSellingAmount` was exhausted.
    mapping(uint256 => bool) public phaseFilledByCap;
    uint256 public phasesFilledByCap;
    bool public soldOut;
    /// @dev Successful claims during vesting (before it ends) and after it finishes.
    uint256 public claimsDuringVesting;
    uint256 public claimsAfterVesting;

    mapping(bytes32 => uint256) public ok;
    mapping(bytes32 => uint256) public reverted;

    constructor(
        Presale presale_,
        IERC20 saleToken_,
        MockERC20 usdt_,
        address owner_,
        address[] memory actors_,
        BuyBounds memory bounds_
    ) {
        bounds = bounds_;
        presale = presale_;
        saleToken = saleToken_;
        usdt = usdt_;
        owner = owner_;
        actors = actors_;
    }

    function actorsLength() external view returns (uint256) {
        return actors.length;
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function buy(uint256 actorSeed, uint256 amount) external {
        address who = _actor(actorSeed);
        amount = bound(amount, STABLE_MIN, bounds.stableMax);
        vm.recordLogs();
        vm.prank(who);
        try presale.buyWithStable(address(usdt), amount, 0) {
            ok["buy"]++;
            _recordPurchase(who);
        } catch {
            reverted["buy"]++;
        }
        _trackPhase();
    }

    /// @dev Purchase with the mock USDC (18 decimals): covers the other stable decimals case.
    function buyUsdc(uint256 actorSeed, uint256 amount) external {
        address who = _actor(actorSeed);
        amount = bound(amount, USDC_MIN, bounds.usdcMax);
        MockERC20 usdc = MockERC20(presale.usdcAddress());
        usdc.mint(who, amount);
        vm.prank(who);
        usdc.approve(address(presale), amount);
        vm.recordLogs();
        vm.prank(who);
        try presale.buyWithStable(address(usdc), amount, 0) {
            ok["buyUsdc"]++;
            _recordPurchase(who);
        } catch {
            reverted["buyUsdc"]++;
        }
        _trackPhase();
    }

    /// @dev Purchase with ETH (the mock feed gives ETH = USD 2,000).
    function buyEth(uint256 actorSeed, uint256 amount) external {
        address who = _actor(actorSeed);
        amount = bound(amount, ETH_MIN, bounds.ethMax);
        vm.deal(who, amount);
        vm.recordLogs();
        vm.prank(who);
        try presale.buyWithEther{value: amount}(0) {
            ok["buyEth"]++;
            _recordPurchase(who);
        } catch {
            reverted["buyEth"]++;
        }
        _trackPhase();
    }

    /// @dev Sums the `tokens` of the `TokenBuy` events of the last call and credits them to the ghost.
    function _recordPurchase(address who) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != address(presale) || logs[i].topics[0] != IPresale.TokenBuy.selector) continue;
            (,, uint256 tokens,) = abi.decode(logs[i].data, (uint256, uint256, uint256, uint256));
            ghostPurchased[who] += tokens;
            ghostTotalPurchased += tokens;
        }
    }

    function _trackPhase() internal {
        uint256 phase = presale.currentPhase();
        reachedPhase[phase] = true;
        if (phase > ghostMaxPhase) ghostMaxPhase = phase;
        for (uint256 i; i < presale.PHASES_COUNT(); i++) {
            (uint256 cap,,, uint256 sold) = presale.phases(i);
            if (!phaseFilledByCap[i] && sold == cap) {
                phaseFilledByCap[i] = true;
                phasesFilledByCap++;
            }
        }
        if (presale.totalSold() == presale.maxSellingAmount()) soldOut = true;
    }

    /// @dev Jumps to a random point of the window of a phase (0, 1 or 2) if it has not passed yet: without this the
    ///      sequence would rarely reach phases 2 and 3, which only advance with time (the caps do not fill up).
    function warpToPhase(uint256 seed) external {
        uint256 k = seed % 3;
        uint256 from = k == 0 ? presale.startingTime() : presale.getPhase(k - 1).endTime;
        uint256 to = presale.getPhase(k).endTime;
        uint256 target = from + bound(seed / 3, 0, to - from - 1);
        if (target > vm.getBlockTimestamp()) {
            vm.warp(target);
            ok["warpToPhase"]++;
        } else {
            reverted["warpToPhase"]++;
        }
    }

    /// @dev Owner blacklist: one time in four it bans an actor and the rest it unbans, so that
    ///      actors are not banned for most of the sequence.
    function toggleBlacklist(uint256 actorSeed) external {
        address who = _actor(actorSeed);
        vm.prank(owner);
        if (actorSeed / 7 % 4 == 0) presale.blackList(who);
        else presale.removeBlacklist(who);
        ok["blacklist"]++;
    }

    function claim(uint256 actorSeed) external {
        address who = _actor(actorSeed);
        uint256 balBefore = saleToken.balanceOf(who);
        uint256 tge = presale.saleStatus().claimStart;
        bool fixedTge = presale.claimStart() != 0;
        vm.prank(who);
        try presale.claim() {
            ok["claim"]++;
            // what was delivered is measured by the balance received, not by what the presale says it should deliver
            uint256 received = saleToken.balanceOf(who) - balBefore;
            ghostClaimed[who] += received;
            ghostTotalClaimed += received;
            if (block.timestamp < tge + presale.VESTING_DURATION()) claimsDuringVesting++;
            else claimsAfterVesting++;
            if (ghostFirstClaimTge == 0) ghostFirstClaimTge = tge;
            if (fixedTge) claimsWithFixedTge++;
            else claimsWithAutoTge++;
        } catch {
            reverted["claim"]++;
        }
    }

    /// @dev Tries to set the TGE with a random `ts`: within the valid range (3 times in 4) or at any
    ///      point up to 60 days after the end. Only the owner can, and only once.
    function setClaimStart(uint256 ts) external {
        // only one time in three tries to set the TGE, so that the automatic one is also exercised
        if (ts % 3 != 0) {
            reverted["setClaimStartSkipped"]++;
            return;
        }
        uint256 end = presale.endingTime();
        if (ts % 4 == 0) {
            ts = bound(ts, 0, end + 60 days);
        } else {
            uint256 lo = end > block.timestamp ? end : block.timestamp;
            uint256 hi = end + presale.MAX_CLAIM_START_DELAY();
            // empty range (the valid window has passed): `bound` would revert
            if (lo > hi) {
                reverted["setClaimStartSkipped"]++;
                return;
            }
            ts = bound(ts, lo, hi);
        }
        vm.prank(owner);
        try presale.setClaimStart(ts) {
            ok["setClaimStart"]++;
        } catch {
            reverted["setClaimStart"]++;
        }
    }

    function setPaused(bool paused_) external {
        vm.startPrank(owner);
        if (paused_ && !presale.paused()) {
            presale.pause();
            ok["pause"]++;
        } else if (!paused_ && presale.paused()) {
            presale.unpause();
            ok["pause"]++;
        } else {
            reverted["pause"]++;
        }
        vm.stopPrank();
    }

    function withdrawUnsold() external {
        uint256 before = saleToken.balanceOf(owner);
        vm.prank(owner);
        try presale.withdrawUnsold() {
            ok["withdrawUnsold"]++;
            ghostOwnerWithdrawn += saleToken.balanceOf(owner) - before;
        } catch {
            reverted["withdrawUnsold"]++;
        }
    }

    /// @dev With the sale token it must always revert: a success does not add to the ghost, so
    ///      `invariant_ownerNeverTakesOwed` detects it. With another token, a mistaken send to
    ///      the presale is simulated first and it is withdrawn in full.
    function emergencyWithdraw(bool useSaleToken, uint256 amount) external {
        address token = useSaleToken ? address(saleToken) : address(usdt);
        amount = bound(amount, 1, 1e30);
        if (!useSaleToken) usdt.mint(address(presale), amount);
        vm.prank(owner);
        try presale.emergencyERC20Withdraw(token, amount) {
            ok[useSaleToken ? bytes32("emergencySale") : bytes32("emergency")]++;
        } catch {
            reverted[useSaleToken ? bytes32("emergencySale") : bytes32("emergency")]++;
        }
    }

    /// @dev POK sent directly to the presale.
    function donate(uint256 amount) external {
        amount = bound(amount, 0, 1_000 ether);
        // with the real PokToken there is no `mint`: the donation does not apply and does not count as useful
        try MockERC20(address(saleToken)).mint(address(presale), amount) {
            ok["donate"]++;
        } catch {
            reverted["donate"]++;
        }
    }

    /// @dev Three times in eight jumps to a point of the vesting (from the effective TGE up to 100 days later,
    ///      which includes the end of the 90 days; a wider margin would put more jumps after vesting and leave
    ///      fewer partial claims); otherwise advances a few seconds within the sale. Without jumps the sequence
    ///      would almost never get to claim. Time never goes back.
    function warp(uint256 dt) external {
        uint256 target;
        if (dt % 8 < 3) {
            target = presale.saleStatus().claimStart + bound(dt / 8, 0, 100 days);
        } else {
            target = vm.getBlockTimestamp() + bound(dt, 0, 1_000);
        }
        if (target > vm.getBlockTimestamp()) vm.warp(target);
        ok["warp"]++;
    }
}
