// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IAggregator
/// @notice Subset of Chainlink's `AggregatorV3Interface` used by `Presale`.
interface IAggregator {
    /// @notice Data of the latest feed round.
    /// @return roundId Round identifier.
    /// @return answer Reported price (8 decimals on ETH/USD feeds).
    /// @return startedAt Time at which the round started.
    /// @return updatedAt Time of the last price update.
    /// @return answeredInRound Round in which the answer was computed.
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}
