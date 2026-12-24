// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Test Chainlink feed with configurable price, timestamp and rounds.
contract MockAggregator {
    int256 public price;
    uint256 public updatedAt;
    uint80 public round = 1;
    uint80 public answeredIn = 1;

    constructor(int256 price_) {
        price = price_;
        updatedAt = block.timestamp;
    }

    function set(int256 price_, uint256 updatedAt_) external {
        price = price_;
        updatedAt = updatedAt_;
    }

    function setRounds(uint80 round_, uint80 answeredIn_) external {
        round = round_;
        answeredIn = answeredIn_;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (round, price, updatedAt, updatedAt, answeredIn);
    }
}
