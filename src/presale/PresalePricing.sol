// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IAggregator} from "../interfaces/IAggregator.sol";
import {IPresale} from "../interfaces/IPresale.sol";
import {PresaleMath} from "../libraries/PresaleMath.sol";
import {PresaleConfig} from "./PresaleConfig.sol";

/// @title PresalePricing
/// @notice Values a payment (stablecoin or ETH) in USD with 18 decimals.
abstract contract PresalePricing is PresaleConfig {
    /// @inheritdoc IPresale
    uint256 public constant MAX_ORACLE_STALENESS = 2 hours;

    /// @inheritdoc IPresale
    function getEtherPrice() public view returns (uint256) {
        (uint80 roundId, int256 price,, uint256 updatedAt, uint80 answeredInRound) =
            IAggregator(dataFeedAddress).latestRoundData();
        if (price <= 0) revert InvalidOraclePrice(price);
        if (updatedAt == 0 || block.timestamp - updatedAt > MAX_ORACLE_STALENESS) revert StaleOraclePrice(updatedAt);
        if (answeredInRound < roundId) revert StaleOracleRound(roundId, answeredInRound);
        return PresaleMath.feedPriceTo18(uint256(price));
    }

    /// @dev USD (18 decimals) value of a stablecoin payment. Reverts on an unsupported token; the decimals
    ///      (<= 18) were validated in the constructor.
    function _stableUsdValue(address token_, uint256 amount_) internal view returns (uint256) {
        uint8 decimals;
        if (token_ == usdtAddress) decimals = usdtDecimals;
        else if (token_ == usdcAddress) decimals = usdcDecimals;
        else revert UnsupportedPaymentToken(token_);
        return PresaleMath.stableToUsd18(amount_, decimals);
    }

    /// @dev USD (18 decimals) value of an ETH payment at the oracle price; the division truncates down
    ///      (less USD credited, in favor of the protocol).
    function _etherUsdValue(uint256 weiAmount_) internal view returns (uint256) {
        return PresaleMath.etherToUsd18(weiAmount_, getEtherPrice());
    }
}
