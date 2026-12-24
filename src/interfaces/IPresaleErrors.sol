// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IPresaleErrors
/// @notice Custom errors of the presale. Declared separately from `IPresale` so that each file stays
///         under about 300 lines (same pattern as OpenZeppelin's `IERC20Errors`).
interface IPresaleErrors {
    /// @notice An address passed to the constructor is the zero address.
    error ZeroAddress();

    /// @notice `startingTime` is in the past.
    error StartInPast();

    /// @notice `endingTime` is not after `startingTime`.
    error InvalidSaleWindow();

    /// @notice `maxSellingAmount` is zero.
    error ZeroMaxSellingAmount();

    /// @notice The cap of a phase is zero.
    /// @param phase Phase index.
    error ZeroCap(uint256 phase);

    /// @notice The cap of a phase does not fit in the storage type.
    /// @param phase Phase index.
    /// @param cap Cap received.
    /// @param max Maximum accepted.
    error PhaseCapTooLarge(uint256 phase, uint256 cap, uint256 max);

    /// @notice The price of a phase is zero.
    /// @param phase Phase index.
    error ZeroPrice(uint256 phase);

    /// @notice The price of a phase does not fit in the storage type.
    /// @param phase Phase index.
    /// @param price Price received.
    /// @param max Maximum accepted.
    error PhasePriceTooLarge(uint256 phase, uint256 price, uint256 max);

    /// @notice A phase deadline is not after that of the previous phase (or the start).
    /// @param phase Phase index.
    error PhasesNotOrdered(uint256 phase);

    /// @notice A phase deadline does not fit in the storage type.
    /// @param phase Phase index.
    /// @param endTime Date received.
    /// @param max Maximum accepted.
    error PhaseEndTimeTooLarge(uint256 phase, uint256 endTime, uint256 max);

    /// @notice The last phase ends after `endingTime`.
    error PhaseEndsAfterSale();

    /// @notice The sum of the phase caps does not match `maxSellingAmount`.
    /// @param capSum Sum of the caps.
    /// @param maxSellingAmount Declared total for sale.
    error CapsMismatch(uint256 capSum, uint256 maxSellingAmount);

    /// @notice The sale token can only be withdrawn with `withdrawUnsold`.
    error SaleTokenNotWithdrawable();

    /// @notice There are no unsold tokens to withdraw.
    error NothingToWithdraw();

    /// @notice The payment token is neither USDT nor USDC.
    /// @param token Token received.
    error UnsupportedPaymentToken(address token);

    /// @notice The payment token has more than 18 decimals.
    /// @param decimals Token decimals.
    error UnsupportedDecimals(uint8 decimals);

    /// @notice Forwarding the ETH to the funds receiver failed.
    error EthTransferFailed();

    /// @notice The buyer is blacklisted.
    /// @param user Blocked address.
    error UserBlacklisted(address user);

    /// @notice The presale has not started yet.
    error SaleNotStarted();

    /// @notice The presale has ended.
    error SaleEnded();

    /// @notice Not enough cap left to cover the purchase.
    error SoldOut();

    /// @notice The amount is not enough to buy any token.
    error AmountTooSmall();

    /// @notice The USD value of the purchase is below the minimum purchase.
    /// @param usdValue USD value of the purchase (18 decimals).
    /// @param minBuyUsd Minimum purchase (USD, 18 decimals).
    error BelowMinBuy(uint256 usdValue, uint256 minBuyUsd);

    /// @notice The purchase would push the wallet over the cumulative maximum.
    /// @param usdValue USD value of the purchase (18 decimals).
    /// @param available USD the wallet can still contribute (18 decimals).
    error WalletLimitExceeded(uint256 usdValue, uint256 available);

    /// @notice The purchase would deliver fewer tokens than the minimum accepted by the buyer.
    /// @param tokens Tokens that would be allocated.
    /// @param minTokensOut Minimum tokens accepted.
    error InsufficientTokensOut(uint256 tokens, uint256 minTokensOut);

    /// @notice The purchase limits are invalid: the minimum is zero or the maximum is below the minimum.
    /// @param minBuyUsd Minimum purchase (USD, 18 decimals).
    /// @param maxPerWalletUsd Cumulative maximum per wallet (USD, 18 decimals).
    error InvalidBuyLimits(uint256 minBuyUsd, uint256 maxPerWalletUsd);

    /// @notice The presale has not ended; currently only `withdrawUnsold` checks this.
    error SaleNotEnded();

    /// @notice The user has no tokens available to claim right now (the TGE has already passed).
    error NothingToClaim();

    /// @notice The TGE has not arrived yet: claiming is not possible.
    /// @param claimStart Effective TGE (set or automatic).
    error ClaimNotStarted(uint256 claimStart);

    /// @notice The TGE has already been set; it can only be set once.
    /// @param claimStart TGE that was set.
    error ClaimStartAlreadySet(uint256 claimStart);

    /// @notice The proposed TGE is earlier than the end of the sale or the current time.
    /// @param ts Proposed TGE.
    /// @param earliest Minimum allowed: the later of `endingTime` and the current time.
    error ClaimStartTooEarly(uint256 ts, uint256 earliest);

    /// @notice The proposed TGE is later than `endingTime + MAX_CLAIM_START_DELAY`.
    /// @param ts Proposed TGE.
    /// @param latest Maximum allowed.
    error ClaimStartTooLate(uint256 ts, uint256 latest);

    /// @notice The oracle returned a non-positive price.
    /// @param price Price returned.
    error InvalidOraclePrice(int256 price);

    /// @notice The oracle price is older than `MAX_ORACLE_STALENESS` (or has no timestamp).
    /// @param updatedAt Time of the last update.
    error StaleOraclePrice(uint256 updatedAt);

    /// @notice The oracle answered with data from an earlier round.
    /// @param roundId Round queried.
    /// @param answeredInRound Round in which the answer was computed.
    error StaleOracleRound(uint80 roundId, uint80 answeredInRound);

    /// @notice The presale does not hold the full `maxSellingAmount`.
    /// @param balance Current sale token balance.
    /// @param required Required balance (`maxSellingAmount`).
    error PresaleNotFunded(uint256 balance, uint256 required);

    /// @notice The phase index is out of range.
    /// @param phase Index received.
    error InvalidPhase(uint256 phase);
}
