// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title ITestStable
/// @notice Interface of the test stablecoin with a public faucet (testnet only, no value).
interface ITestStable {
    /// @notice The address already used the faucet and the cooldown has not elapsed yet.
    /// @param account Address that called `faucet`.
    /// @param availableAt Timestamp (seconds) from which it can call again.
    error FaucetCooldownActive(address account, uint256 availableAt);

    /// @notice The faucet amount was delivered to an address.
    /// @param account Address that received the tokens.
    /// @param amount Amount delivered, with 6 decimals.
    /// @param nextAvailableAt Timestamp from which `account` can use the faucet again.
    event FaucetDripped(address indexed account, uint256 amount, uint256 nextAvailableAt);

    /// @notice Mints `FAUCET_AMOUNT` to the caller if the cooldown has elapsed.
    function faucet() external;

    /// @notice Earliest time at which `account` can use the faucet again.
    /// @param account Address to query.
    /// @return Timestamp in seconds; 0 if the address never used it.
    function nextFaucetTime(address account) external view returns (uint256);

    /// @notice Amount delivered by each `faucet` call, with 6 decimals.
    /// @return The amount in base units.
    function FAUCET_AMOUNT() external view returns (uint256);

    /// @notice Seconds an address must wait between two `faucet` calls.
    /// @return The cooldown in seconds.
    function FAUCET_COOLDOWN() external view returns (uint256);
}
