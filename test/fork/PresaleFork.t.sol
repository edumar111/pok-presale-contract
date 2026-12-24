// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {Presale} from "src/Presale.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";
import {IAggregator} from "src/interfaces/IAggregator.sol";
import {MockERC20} from "test/mocks/MockERC20.sol";

/// @dev Feed metadata not exposed by `IAggregator`.
interface IFeedMetadata {
    function decimals() external view returns (uint8);
    function description() external view returns (string memory);
}

/// @notice `Presale` purchase with ETH against the real Chainlink ETH/USD feed on Sepolia.
/// @dev Uses the latest block, so no specific price is assumed. Skipped without `SEPOLIA_RPC_URL`.
contract PresaleForkTest is Test {
    /// @dev Chainlink ETH/USD proxy on Sepolia.
    address internal constant ETH_USD_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;

    // Sale parameters (docs/TOKENOMICS.md)
    uint256 internal constant PRICE_1 = 10_000; // USD 0.010 (6 decimals)
    uint256 internal constant PRICE_2 = 15_000;
    uint256 internal constant PRICE_3 = 20_000;
    uint256 internal constant PHASE_CAP = 10_000_000 ether;
    uint256 internal constant MAX = 30_000_000 ether;
    uint256 internal constant MIN_BUY = 10e18; // USD 10
    uint256 internal constant MAX_WALLET = 5_000e18; // USD 5,000
    uint256 internal constant MAX_ORACLE_STALENESS = 2 hours;

    // Test parameters
    uint256 internal constant FEED_DECIMALS_SCALE = 1e8;
    uint256 internal constant FEED_TO_18 = 1e10;
    uint256 internal constant PRICE_SCALE = 1e6;
    uint256 internal constant WEI_PER_ETHER = 1e18;
    uint256 internal constant TARGET_USD = 100e18; // USD 100
    uint256 internal constant PHASE_1_DURATION = 10 days;
    uint256 internal constant PHASE_2_DURATION = 20 days;
    uint256 internal constant SALE_DURATION = 30 days;
    uint256 internal constant ANCHOR_TOKENS = 10_000 ether; // USD 100 / USD 0.010
    uint256 internal constant ANCHOR_REL_TOLERANCE = 1e12; // 1e-6 in WAD (1e18 = 100%)

    Presale internal presale;
    address internal receiver = makeAddr("receiver");
    address internal alice = makeAddr("alice");

    function setUp() public {
        string memory rpc = vm.envOr("SEPOLIA_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
        }
        vm.createSelectFork(vm.rpcUrl("sepolia"));

        MockERC20 token = new MockERC20("Sale", "SALE", 18);
        MockERC20 usdt = new MockERC20("USDT", "USDT", 6);
        MockERC20 usdc = new MockERC20("USDC", "USDC", 18);

        uint256 start = block.timestamp;
        IPresale.Phase[3] memory ph;
        ph[0] = IPresale.Phase(PHASE_CAP, PRICE_1, start + PHASE_1_DURATION, 0);
        ph[1] = IPresale.Phase(PHASE_CAP, PRICE_2, start + PHASE_2_DURATION, 0);
        ph[2] = IPresale.Phase(PHASE_CAP, PRICE_3, start + SALE_DURATION, 0);
        presale = new Presale(
            address(token),
            address(usdt),
            address(usdc),
            receiver,
            ETH_USD_FEED,
            MAX,
            start,
            start + SALE_DURATION,
            IPresale.BuyLimits(MIN_BUY, MAX_WALLET),
            ph
        );
        token.mint(address(presale), MAX);
        vm.deal(alice, 100 ether);
    }

    /// @dev Wei worth `usd18` dollars at `price8`.
    function _weiForUsd(uint256 usd18, int256 price8) internal pure returns (uint256) {
        return usd18 * FEED_DECIMALS_SCALE / uint256(price8);
    }

    function testFork_FeedHasEightDecimalsAndEthUsdDescription() public view {
        assertEq(IFeedMetadata(ETH_USD_FEED).decimals(), 8, "FEED_TO_18 assumes 8 decimals");
        assertEq(IFeedMetadata(ETH_USD_FEED).description(), "ETH / USD");
    }

    function testFork_FeedAgeIsReported() public view {
        (,,, uint256 updatedAt,) = IAggregator(ETH_USD_FEED).latestRoundData();
        assertGt(updatedAt, 0);
        assertLe(updatedAt, block.timestamp);
        console.log("feed age (s):", block.timestamp - updatedAt);
    }

    /// @dev Skipped if the testnet feed is stale; the next test covers that case.
    function testFork_BuyWithEtherMatchesRealFeedPrice() public {
        (, int256 price8,, uint256 updatedAt,) = IAggregator(ETH_USD_FEED).latestRoundData();
        assertGt(price8, 0, "the real feed must return a positive price");
        if (block.timestamp - updatedAt > MAX_ORACLE_STALENESS) {
            vm.skip(true, "Sepolia ETH/USD feed is stale (>2 h): the happy path cannot be checked now");
        }

        uint256 weiAmount = _weiForUsd(TARGET_USD, price8);

        // same formula as the contract
        uint256 expectedUsd = weiAmount * (uint256(price8) * FEED_TO_18) / WEI_PER_ETHER;
        uint256 expectedTokens = expectedUsd * PRICE_SCALE / PRICE_1;
        assertGe(expectedUsd, MIN_BUY);
        assertLe(expectedUsd, MAX_WALLET);

        uint256 receiverBefore = receiver.balance;
        vm.expectEmit(true, true, false, true, address(presale));
        emit IPresale.TokenBuy(alice, address(0), weiAmount, expectedUsd, expectedTokens, 0);
        vm.prank(alice);
        presale.buyWithEther{value: weiAmount}(expectedTokens);

        assertEq(presale.purchased(alice), expectedTokens);
        assertEq(presale.totalSold(), expectedTokens);
        assertEq(receiver.balance - receiverBefore, weiAmount, "the ETH reaches the receiver");
        assertEq(address(presale).balance, 0, "the presale holds no ETH");

        // Independent check from the USD target: rounding may only take tokens away, never add them.
        uint256 anchorTokens = TARGET_USD * PRICE_SCALE / PRICE_1;
        assertEq(anchorTokens, ANCHOR_TOKENS, "anchor: USD 100 / USD 0.010");
        uint256 purchased = presale.purchased(alice);
        assertLe(purchased, anchorTokens, "never receives extra");
        uint256 maxLoss = (uint256(price8) / FEED_DECIMALS_SCALE + 1) * PRICE_SCALE / PRICE_1 + 1;
        assertLe(anchorTokens - purchased, maxLoss, "msg.value rounding deviation");
        assertApproxEqRel(purchased, ANCHOR_TOKENS, ANCHOR_REL_TOLERANCE);
    }

    /// @dev Moves the clock more than 2 hours past the last feed update.
    function testFork_RevertWhen_RealFeedDataIsOlderThanTwoHours() public {
        (, int256 price8,, uint256 updatedAt,) = IAggregator(ETH_USD_FEED).latestRoundData();
        uint256 weiAmount = _weiForUsd(TARGET_USD, price8);

        uint256 target = updatedAt + MAX_ORACLE_STALENESS + 1;
        uint256 warpTo = target > block.timestamp ? target : block.timestamp;
        if (warpTo > presale.startingTime() + PHASE_1_DURATION) {
            vm.skip(true, "feed not updated for more than 10 days: outside phase 1 of the test window");
        }
        vm.warp(warpTo);
        assertGe(block.timestamp, presale.startingTime(), "within the sale window");
        assertGt(block.timestamp - updatedAt, MAX_ORACLE_STALENESS, "stale data");

        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.StaleOraclePrice.selector, updatedAt));
        vm.prank(alice);
        presale.buyWithEther{value: weiAmount}(0);
    }
}
