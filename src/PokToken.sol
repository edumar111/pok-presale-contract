// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";

/// @title PokToken
/// @notice Fixed-supply ERC-20 (100M, 18 decimals) with `permit` support (EIP-2612).
/// @dev No owner, no `mint`, no `burn` and no pause. The entire supply is distributed
///      to the custodians in the constructor (`docs/DESIGN_DECISIONS.md`); there is no other way to create tokens.
contract PokToken is ERC20, ERC20Permit {
    /// @notice The `recipients` and `amounts` arrays have different lengths.
    error LengthMismatch();

    /// @notice One of the recipients is the zero address.
    error ZeroAddress();

    /// @notice The sum of the distributed amounts is not exactly `TOTAL_SUPPLY`.
    error InvalidSupply();

    /// @notice Fixed total token supply: 100,000,000 POK.
    uint256 public constant TOTAL_SUPPLY = 100_000_000 ether;

    /// @notice Mints the entire supply to the custodians; reverts if the sum is not exactly `TOTAL_SUPPLY`.
    /// @param recipients Custodians that receive the supply.
    /// @param amounts Amount minted to each custodian, in the same order as `recipients`.
    constructor(address[] memory recipients, uint256[] memory amounts) ERC20("POK", "POK") ERC20Permit("POK") {
        if (recipients.length != amounts.length) revert LengthMismatch();
        uint256 total;
        for (uint256 i; i < recipients.length; ++i) {
            if (recipients[i] == address(0)) revert ZeroAddress();
            _mint(recipients[i], amounts[i]);
            total += amounts[i];
        }
        if (total != TOTAL_SUPPLY) revert InvalidSupply();
    }
}
