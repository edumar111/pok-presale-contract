// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Presale} from "src/Presale.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";
import {MockAggregator} from "test/mocks/MockAggregator.sol";
import {IPresale} from "src/interfaces/IPresale.sol";

/// @notice Common base for the `Presale` unit tests: scenario B (docs/TOKENOMICS.md, section 4).
abstract contract PresaleBase is Test {
    uint256 internal constant PRICE_1 = 10_000; // USD 0.010
    uint256 internal constant PRICE_2 = 15_000; // USD 0.015
    uint256 internal constant PRICE_3 = 20_000; // USD 0.020
    uint256 internal constant PHASE_CAP = 10_000_000 ether;
    uint256 internal constant MAX = 30_000_000 ether;
    uint256 internal constant MIN_BUY = 10e18; // USD 10 (18 decimals)
    uint256 internal constant MAX_WALLET = 5_000e18; // USD 5,000 (18 decimals)
    uint256 internal constant ETH_PRICE = 2000e8; // ETH = USD 2000 (8 decimals)

    Presale internal presale;
    MockERC20 internal saleToken;
    MockERC20 internal usdt; // 6 decimals
    MockERC20 internal usdc; // 18 decimals (covers the 18-decimal case)
    MockAggregator internal feed;

    address internal owner = address(this);
    address internal receiver = makeAddr("receiver");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    uint256 internal start;
    uint256 internal end;

    function setUp() public virtual {
        vm.warp(1_000_000);
        start = vm.getBlockTimestamp() + 100;
        end = start + 5000;

        saleToken = new MockERC20("Sale", "SALE", 18);
        usdt = new MockERC20("USDT", "USDT", 6);
        usdc = new MockERC20("USDC", "USDC", 18);
        feed = new MockAggregator(int256(ETH_PRICE));

        presale = _deployMain();
        // the supply arrives through the PokToken distribution, not through a transferFrom from the owner
        saleToken.mint(address(presale), MAX);

        usdt.mint(alice, 10_000_000e6);
        usdc.mint(alice, 10_000_000 ether);
        usdt.mint(bob, 10_000_000e6);
        vm.prank(alice);
        usdt.approve(address(presale), type(uint256).max);
        vm.prank(alice);
        usdc.approve(address(presale), type(uint256).max);
        vm.prank(bob);
        usdt.approve(address(presale), type(uint256).max);
        vm.deal(alice, 1000 ether);
    }

    function _phases() internal view returns (IPresale.Phase[3] memory ph) {
        ph[0] = IPresale.Phase(PHASE_CAP, PRICE_1, start + 1000, 0);
        ph[1] = IPresale.Phase(PHASE_CAP, PRICE_2, start + 2000, 0);
        ph[2] = IPresale.Phase(PHASE_CAP, PRICE_3, start + 3000, 0);
    }

    /// @dev Main presale of each suite; suites that fill phases replace it with one without limits.
    function _deployMain() internal virtual returns (Presale) {
        return _deploy(address(saleToken), address(usdt), receiver, _phases());
    }

    /// @dev Deployment with the project's real limits (10 and 5,000 USD).
    function _deploy(address token, address usdt_, address receiver_, IPresale.Phase[3] memory ph)
        internal
        returns (Presale)
    {
        return new Presale(
            token,
            usdt_,
            address(usdc),
            receiver_,
            address(feed),
            MAX,
            start,
            end,
            IPresale.BuyLimits(MIN_BUY, MAX_WALLET),
            ph
        );
    }

    /// @dev Deployment with no effective limits (minimum 1 wei of USD, unlimited maximum).
    function _deployNoLimits(address token, address usdt_, address receiver_, IPresale.Phase[3] memory ph)
        internal
        returns (Presale)
    {
        return new Presale(
            token,
            usdt_,
            address(usdc),
            receiver_,
            address(feed),
            MAX,
            start,
            end,
            IPresale.BuyLimits(1, type(uint256).max),
            ph
        );
    }

    /// @dev Instant at which everything bought is vested with the automatic TGE (without `setClaimStart`).
    function _fullyVestedTime() internal view returns (uint256) {
        return end + presale.MAX_CLAIM_START_DELAY() + presale.VESTING_DURATION();
    }

    function _buyUsdt(address who, uint256 amount) internal {
        vm.prank(who);
        presale.buyWithStable(address(usdt), amount, 0);
    }
}
