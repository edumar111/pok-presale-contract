// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {VestingWallet} from "@openzeppelin/contracts/finance/VestingWallet.sol";
import {VestingWalletCliff} from "@openzeppelin/contracts/finance/VestingWalletCliff.sol";

/// @title TeamVesting
/// @notice Holds the team's 15,000,000 POK: 12-month cliff and linear vesting through month 36.
/// @dev No logic of its own: it is OpenZeppelin v5's `VestingWalletCliff` (which is `abstract`) made concrete.
///      `startTimestamp` is the TGE; the deployment script sets it equal to `presale.claimStart()`.
///      With a 365-day cliff and a 1,095-day duration, 5,000,000 POK (12/36) are released all at once at day 365
///      and the rest grows linearly until the full amount is released at day 1,095.
///
///      Risks inherited from OpenZeppelin:
///      - The owner (the beneficiary) can be changed with `transferOwnership`.
///      - `renounceOwnership` would lock the tokens forever: `release(token)` would send to
///        the zero address and reverts. With ETH it does not revert: `release()` would send it to the zero
///        address and it would be lost.
///      - `release` does not revert on a zero amount (it just emits `ERC20Released` with 0).
contract TeamVesting is VestingWalletCliff {
    /// @notice Cliff duration: 12 months (365 days) from the TGE.
    uint64 public constant CLIFF_DURATION = 365 days;

    /// @notice Total vesting duration: 36 months (1,095 days) from the TGE.
    uint64 public constant VESTING_DURATION = 1_095 days;

    /// @param beneficiary Vesting beneficiary and owner; receives the released tokens.
    /// @param startTimestamp Vesting start (TGE), in Unix seconds.
    constructor(address beneficiary, uint64 startTimestamp)
        VestingWallet(beneficiary, startTimestamp, VESTING_DURATION)
        VestingWalletCliff(CLIFF_DURATION)
    {}
}
