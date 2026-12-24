// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title PresaleMath
/// @notice Pure presale math: decimal conversion, rounding and the allocation within one phase.
/// @dev All functions are `internal pure`. Rounding rule, always in favor of the protocol:
///      tokens down, cost up and USD value of ETH down. Multiply before dividing.
library PresaleMath {
    /// @dev Scale of the phase price: USD with 6 decimals per token.
    uint256 internal constant PRICE_SCALE = 1e6;

    /// @dev Factor to take the Chainlink feed price from 8 to 18 decimals.
    uint256 internal constant FEED_TO_18 = 1e10;

    /// @dev One ETH in wei.
    uint256 internal constant WEI_PER_ETHER = 1e18;

    /// @notice Tokens bought by a USD value at a phase price.
    /// @param usd18 USD with 18 decimals.
    /// @param price6 USD (6 decimals) per token.
    /// @return Tokens (18 decimals), rounded down: the buyer never receives extra.
    function usdToTokens(uint256 usd18, uint256 price6) internal pure returns (uint256) {
        return usd18 * PRICE_SCALE / price6;
    }

    /// @notice USD cost of a token amount at a phase price.
    /// @param tokens Tokens (18 decimals).
    /// @param price6 USD (6 decimals) per token.
    /// @return USD with 18 decimals, rounded up.
    function tokensToUsdCeil(uint256 tokens, uint256 price6) internal pure returns (uint256) {
        return (tokens * price6 + PRICE_SCALE - 1) / PRICE_SCALE;
    }

    /// @notice Allocates to a phase as much of the remaining amount as it can take.
    /// @param remaining USD (18 decimals) left to allocate.
    /// @param available Free tokens in the phase.
    /// @param price6 USD (6 decimals) per token.
    /// @return tokens Tokens allocated in the phase.
    /// @return remainingAfter USD left to allocate (0 if the phase covers the whole amount).
    function fillPhase(uint256 remaining, uint256 available, uint256 price6)
        internal
        pure
        returns (uint256 tokens, uint256 remainingAfter)
    {
        uint256 wanted = usdToTokens(remaining, price6);
        if (wanted <= available) return (wanted, 0);
        // the whole phase cap is consumed; cost rounded up
        uint256 cost = tokensToUsdCeil(available, price6);
        return (available, cost >= remaining ? 0 : remaining - cost);
    }

    /// @notice USD (18 decimals) value of a stablecoin amount.
    /// @dev Precondition: `decimals <= 18` (checked by the `PresaleConfig` constructor).
    /// @param amount Amount in the stablecoin's units.
    /// @param decimals Stablecoin decimals.
    /// @return USD with 18 decimals; exact conversion.
    function stableToUsd18(uint256 amount, uint8 decimals) internal pure returns (uint256) {
        return amount * 10 ** (18 - decimals);
    }

    /// @notice USD (18 decimals) value of an ETH amount.
    /// @param weiAmount ETH in wei.
    /// @param ethPrice18 Price of 1 ETH in USD with 18 decimals.
    /// @return USD with 18 decimals, rounded down (less USD credited, in favor of the protocol).
    function etherToUsd18(uint256 weiAmount, uint256 ethPrice18) internal pure returns (uint256) {
        return weiAmount * ethPrice18 / WEI_PER_ETHER;
    }

    /// @notice Feed price (8 decimals) to 18 decimals.
    /// @param price8 Positive price with 8 decimals.
    /// @return Price with 18 decimals; exact conversion.
    function feedPriceTo18(uint256 price8) internal pure returns (uint256) {
        return price8 * FEED_TO_18;
    }
}
