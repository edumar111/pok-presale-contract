// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IPresaleErrors} from "./IPresaleErrors.sol";
import {IPresaleClaim} from "./IPresaleClaim.sol";

/// @dev Number of presale phases. Solidity does not allow constants inside an `interface`, and the
///      structs need the array length.
uint256 constant PRESALE_PHASES_COUNT = 3;

/// @title IPresale
/// @notice External surface of the phased presale (FCFS): types, events and functions consumed by the dApp.
///         Each phase has its own cap, price (USD with 6 decimals per token) and deadline. A phase
///         closes when it fills up or its deadline passes. A purchase that crosses a phase boundary is split
///         across the prices of the phases involved.
/// @dev The contract does not receive the tokens in the constructor: the supply arrives through the `PokToken`
///      distribution to the precomputed address. Purchases revert while the balance is below
///      `maxSellingAmount`. The errors are in `IPresaleErrors`.
interface IPresale is IPresaleErrors, IPresaleClaim {
    /// @notice Parameters of a phase.
    /// @param cap Tokens for sale in the phase (18 decimals).
    /// @param price USD (6 decimals) per token.
    /// @param endTime Deadline timestamp of the phase.
    /// @param sold Tokens sold in the phase.
    struct Phase {
        uint256 cap;
        uint256 price;
        uint256 endTime;
        uint256 sold;
    }

    /// @notice Per-wallet purchase limits, both in USD with 18 decimals.
    /// @dev Grouped in a struct because 11 separate constructor parameters cause "stack too deep"
    ///      without `via_ir`.
    /// @param minBuyUsd Minimum purchase.
    /// @param maxPerWalletUsd Cumulative maximum per wallet.
    struct BuyLimits {
        uint256 minBuyUsd;
        uint256 maxPerWalletUsd;
    }

    /// @notice Result of a quote: the first reason why the purchase would revert, or `Ok`.
    /// @dev The order of the values follows the order of the purchase checks.
    /// @param Ok The purchase with these inputs would be allocated (subject to per-wallet limits and blacklist).
    /// @param Paused Purchases are paused.
    /// @param NotStarted The presale has not started yet.
    /// @param Ended The presale has ended.
    /// @param NotFunded The contract does not hold the full `maxSellingAmount`.
    /// @param SoldOut Not enough cap left to cover the amount.
    /// @param AmountTooSmall The amount is not enough to buy any token.
    enum QuoteStatus {
        Ok,
        Paused,
        NotStarted,
        Ended,
        NotFunded,
        SoldOut,
        AmountTooSmall
    }

    /// @notice Quote for a purchase with the per-phase breakdown.
    /// @dev If the allocation fails (`SoldOut` or `AmountTooSmall`), `tokens`, `tokensPerPhase` and `finalPhase`
    ///      are zero. If only the sale state blocks it, the allocation is still filled in (preview).
    /// @param status First blocking reason, or `Ok`.
    /// @param usdValue USD value of the purchase (18 decimals); compare with `minBuyUsd` and `userInfo().remainingUsd`.
    /// @param tokens Total tokens that would be allocated (18 decimals).
    /// @param tokensPerPhase Tokens allocated in each phase.
    /// @param finalPhase Active phase after the purchase (that of the last allocation).
    struct Quote {
        QuoteStatus status;
        uint256 usdValue;
        uint256 tokens;
        uint256[PRESALE_PHASES_COUNT] tokensPerPhase;
        uint256 finalPhase;
    }

    /// @notice Presale state for rendering the dApp.
    /// @param currentPhase Effective phase (first neither full nor expired); `PHASES_COUNT` if all are closed.
    /// @param phases Parameters and amount sold for each phase.
    /// @param totalSold Total tokens sold.
    /// @param startingTime Presale start.
    /// @param endingTime Presale end.
    /// @param paused Purchases are paused.
    /// @param funded The contract holds the full `maxSellingAmount`.
    /// @param claimStart Effective TGE: the one set or, if none was set, `endingTime + MAX_CLAIM_START_DELAY`.
    /// @param claimStartSet The owner set the TGE (if `false`, `claimStart` is the latest possible date).
    struct SaleStatus {
        uint256 currentPhase;
        Phase[PRESALE_PHASES_COUNT] phases;
        uint256 totalSold;
        uint256 startingTime;
        uint256 endingTime;
        bool paused;
        bool funded;
        uint256 claimStart;
        bool claimStartSet;
    }

    /// @notice Data of a wallet.
    /// @param purchased Total tokens bought (does not decrease on claim).
    /// @param usdContributed USD (18 decimals) charged to the wallet.
    /// @param remainingUsd USD (18 decimals) it can still contribute up to the per-wallet maximum.
    /// @param claimed Tokens already claimed.
    /// @param claimable Tokens claimable now.
    struct UserInfo {
        uint256 purchased;
        uint256 usdContributed;
        uint256 remainingUsd;
        uint256 claimed;
        uint256 claimable;
    }

    /// @notice Emitted on every purchase.
    /// @param user Buyer.
    /// @param paymentToken Payment token (`address(0)` for ETH).
    /// @param paid Amount paid, in the payment token's units.
    /// @param usd USD (18 decimals) counted toward the limits; equal to the value used to allocate tokens.
    /// @param tokens Tokens allocated.
    /// @param phase Active phase after the purchase.
    event TokenBuy(
        address indexed user, address indexed paymentToken, uint256 paid, uint256 usd, uint256 tokens, uint256 phase
    );

    /// @notice Emitted when the active phase advances.
    /// @param newPhase New active phase.
    event PhaseChanged(uint256 indexed newPhase);

    /// @notice Emitted when a user's blacklist status changes.
    /// @param user User.
    /// @param status New status.
    event Blacklisted(address indexed user, bool status);

    /// @notice Emitted when the owner withdraws the unsold tokens.
    /// @param to Withdrawal recipient.
    /// @param amount Tokens withdrawn.
    event UnsoldWithdrawn(address indexed to, uint256 amount);

    /// @notice Emitted on an emergency withdrawal.
    /// @param token Token withdrawn.
    /// @param amount Amount withdrawn.
    event EmergencyWithdraw(address indexed token, uint256 amount);

    /* ---------------------------------- Admin --------------------------------- */

    /// @notice Blocks a user's purchases.
    /// @param user_ User to block.
    function blackList(address user_) external;

    /// @notice Removes a user from the blacklist.
    /// @param user_ User to unblock.
    function removeBlacklist(address user_) external;

    /// @notice Pauses purchases. Does not affect `claim` or `withdrawUnsold`.
    function pause() external;

    /// @notice Resumes purchases.
    function unpause() external;

    /// @notice Withdraws the unsold tokens to the owner once the presale has ended. Leaves in the contract
    ///         the amount owed to buyers (`totalSold - totalClaimed`).
    function withdrawUnsold() external;

    /// @notice Emergency withdrawal of other tokens sent by mistake. The sale token cannot be
    ///         withdrawn this way: it only leaves through `withdrawUnsold`.
    /// @param tokenAddress_ Token to withdraw.
    /// @param amount_ Amount to withdraw.
    function emergencyERC20Withdraw(address tokenAddress_, uint256 amount_) external;

    /* ---------------------------------- Buy ----------------------------------- */

    /// @notice Buys with USDT/USDC. The buyer pays the full `amount_` (there are no refunds), so
    ///         the entire USD value of `amount_` counts toward the limits, including dust that buys no tokens.
    ///         The per-wallet maximum applies to the whole purchase even if it crosses phases.
    /// @param tokenUsedToBuy_ Address of the stablecoin used.
    /// @param amount_ Stablecoin amount (in its own decimals).
    /// @param minTokensOut_ Minimum tokens accepted; protects against phase changes between quote and purchase.
    function buyWithStable(address tokenUsedToBuy_, uint256 amount_, uint256 minTokensOut_) external;

    /// @notice Buys with ETH at the oracle price; the ETH is forwarded to the funds receiver.
    ///         The counted USD value truncates down; that same value allocates tokens and counts toward the limits.
    /// @param minTokensOut_ Minimum tokens accepted; protects against phase or ETH price changes.
    function buyWithEther(uint256 minTokensOut_) external payable;

    /* ---------------------------------- Views --------------------------------- */

    /// @notice Parameters and amount sold of a phase.
    /// @param phase_ Phase index (0 to `PHASES_COUNT - 1`).
    /// @return The phase.
    function getPhase(uint256 phase_) external view returns (Phase memory);

    /// @notice Quotes a USDT/USDC purchase with the same logic as `buyWithStable`. Does not revert because of
    ///         the sale state (`status` reports it); ignores per-wallet limits and the blacklist.
    /// @dev Reverts with `UnsupportedPaymentToken` or `UnsupportedDecimals`, like the purchase.
    /// @param tokenUsedToBuy_ Stablecoin address.
    /// @param amount_ Stablecoin amount (in its own decimals).
    /// @return Quote with per-phase breakdown.
    function quoteStable(address tokenUsedToBuy_, uint256 amount_) external view returns (Quote memory);

    /// @notice Quotes an ETH purchase with the same logic as `buyWithEther`. Does not revert because of
    ///         the sale state (`status` reports it); ignores per-wallet limits and the blacklist.
    /// @dev Reverts if the oracle is invalid or stale, like `getEtherPrice`.
    /// @param weiAmount_ ETH to pay, in wei.
    /// @return Quote with per-phase breakdown.
    function quoteEther(uint256 weiAmount_) external view returns (Quote memory);

    /// @notice Presale state in a single read. Never reverts.
    /// @return State with the effective phase, the phases, dates, pause, funding and TGE.
    function saleStatus() external view returns (SaleStatus memory);

    /// @notice Data of a wallet in a single read. Never reverts.
    /// @param user_ Wallet to query.
    /// @return Tokens bought, USD contributed, USD remaining, tokens claimed and claimable now.
    function userInfo(address user_) external view returns (UserInfo memory);

    /// @notice ETH price in USD with 18 decimals. Checks that the price is positive and not stale.
    /// @return Price of 1 ETH in USD with 18 decimals.
    function getEtherPrice() external view returns (uint256);

    /* --------------------------------- Getters -------------------------------- */

    /// @notice Number of presale phases.
    function PHASES_COUNT() external view returns (uint256);

    /// @notice Maximum accepted age of the oracle price.
    function MAX_ORACLE_STALENESS() external view returns (uint256);

    /// @notice Token being sold.
    function saleTokenAddress() external view returns (address);

    /// @notice USDT accepted as payment.
    function usdtAddress() external view returns (address);

    /// @notice USDC accepted as payment.
    function usdcAddress() external view returns (address);

    /// @notice Receiver of the purchase funds.
    function fundsReceiverAddress() external view returns (address);

    /// @notice Chainlink ETH/USD feed.
    function dataFeedAddress() external view returns (address);

    /// @notice Total tokens for sale; the contract must hold all of it to accept purchases.
    function maxSellingAmount() external view returns (uint256);

    /// @notice Presale start.
    function startingTime() external view returns (uint256);

    /// @notice Presale end.
    function endingTime() external view returns (uint256);

    /// @notice Minimum purchase in USD with 18 decimals.
    function minBuyUsd() external view returns (uint256);

    /// @notice Cumulative maximum per wallet in USD with 18 decimals.
    function maxPerWalletUsd() external view returns (uint256);

    /// @notice Parameters of a phase by index (see `getPhase` for the version that reverts with `InvalidPhase`).
    /// @param index Phase index.
    function phases(uint256 index) external view returns (uint256 cap, uint256 price, uint256 endTime, uint256 sold);

    /// @notice Total tokens sold.
    function totalSold() external view returns (uint256);

    /// @notice Index of the active phase after the last purchase.
    function currentPhase() external view returns (uint256);

    /// @notice Whether an address is blocked from purchasing.
    /// @param user Address to query.
    function isBlacklisted(address user) external view returns (bool);

    /// @notice USD (18 decimals) charged to each user. Counts the full payment, including dust
    ///         that does not buy any token (there are no refunds).
    /// @param user Address to query.
    function usdContributed(address user) external view returns (uint256);
}
