// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script} from "forge-std/Script.sol";
import {TestStable} from "../src/test-tokens/TestStable.sol";
import {MockAggregator} from "../test/mocks/MockAggregator.sol";

/// @title HelperConfig
/// @notice External configuration by `block.chainid`: payment tokens and ETH/USD feed.
/// @dev Anvil and Sepolia deploy two `TestStable` (tUSDT and tUSDC, with a public faucet) from the deployer; Anvil
///      also deploys a `MockAggregator`, while Sepolia uses the real Chainlink feed. Everything is deployed
///      here, before `Deploy` reads the nonce, so as not to change the precomputed token address.
///      Note: Anvil's `MockAggregator` sets `updatedAt` when deployed; after 2 hours ETH purchases
///      revert on a stale price unless it is refreshed with `set(price, updatedAt)`.
contract HelperConfig is Script {
    /// @notice The network has no configuration.
    /// @param chainId Network id.
    error UnsupportedChain(uint256 chainId);

    /// @notice External addresses the deployment needs.
    /// @param usdt USDT payment token.
    /// @param usdc USDC payment token.
    /// @param ethUsdFeed Chainlink ETH/USD feed (8 decimals).
    struct NetworkConfig {
        address usdt;
        address usdc;
        address ethUsdFeed;
    }

    uint256 internal constant ANVIL_CHAIN_ID = 31337;
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;

    /// @notice Chainlink ETH/USD feed (proxy) on Sepolia; see `test/fork/PresaleFork.t.sol`.
    address public constant SEPOLIA_ETH_USD_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;

    /// @notice Names and symbols of the test stablecoins: they make clear these are not the real ones.
    string public constant USDT_NAME = "POK Demo Test USDT";
    string public constant USDT_SYMBOL = "tUSDT";
    string public constant USDC_NAME = "POK Demo Test USDC";
    string public constant USDC_SYMBOL = "tUSDC";

    /// @notice Decimals of the ETH/USD feed.
    uint8 public constant FEED_DECIMALS = 8;

    /// @notice ETH price of the local mock: USD 2,000 with 8 decimals. Test value, not a production one.
    int256 public constant MOCK_ETH_PRICE = 2_000e8;

    /// @notice Returns the current network's configuration and deploys the test stablecoins from `deployer`.
    /// @param deployer EOA that signs the stablecoin deployments (and the mock feed on Anvil).
    /// @return The network configuration.
    function getConfig(address deployer) external returns (NetworkConfig memory) {
        if (block.chainid == ANVIL_CHAIN_ID) return _anvilConfig(deployer);
        if (block.chainid == SEPOLIA_CHAIN_ID) return _sepoliaConfig(deployer);
        revert UnsupportedChain(block.chainid);
    }

    function _sepoliaConfig(address deployer) private returns (NetworkConfig memory) {
        vm.startBroadcast(deployer);
        (address usdt, address usdc) = _deployStables();
        vm.stopBroadcast();
        return NetworkConfig(usdt, usdc, SEPOLIA_ETH_USD_FEED);
    }

    function _anvilConfig(address deployer) private returns (NetworkConfig memory) {
        vm.startBroadcast(deployer);
        (address usdt, address usdc) = _deployStables();
        MockAggregator feed = new MockAggregator(MOCK_ETH_PRICE);
        vm.stopBroadcast();
        return NetworkConfig(usdt, usdc, address(feed));
    }

    /// @dev Must be called inside a broadcast. The order (tUSDT, then tUSDC) fixes the deployer's nonces.
    function _deployStables() private returns (address usdt, address usdc) {
        usdt = address(new TestStable(USDT_NAME, USDT_SYMBOL));
        usdc = address(new TestStable(USDC_NAME, USDC_SYMBOL));
    }
}
