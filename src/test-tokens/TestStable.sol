// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ITestStable} from "../interfaces/ITestStable.sol";

/// @title TestStable
/// @notice Test USDT or USDC (6 decimals) with a public faucet rate-limited per address and over time.
/// @dev Testnet only. No owner, no public `mint` or `burn`: the only issuance is `faucet`. The per-address
///      limit can be bypassed with multiple wallets (risk R12 in `docs/SECURITY.md`).
contract TestStable is ERC20, ITestStable {
    /// @inheritdoc ITestStable
    uint256 public constant FAUCET_AMOUNT = 5_000e6;

    /// @inheritdoc ITestStable
    uint256 public constant FAUCET_COOLDOWN = 24 hours;

    uint8 private constant DECIMALS = 6;

    /// @dev Earliest time at which each account can call `faucet` again; 0 if it never used it. Depends only
    ///      on the caller: moving tokens does not change it.
    mapping(address => uint256) private _nextFaucetTime;

    /// @param name_ Token name; must make clear that it is a test token.
    /// @param symbol_ Token symbol; must make clear that it is a test token.
    constructor(string memory name_, string memory symbol_) ERC20(name_, symbol_) {}

    /// @inheritdoc ITestStable
    function faucet() external {
        uint256 next = _nextFaucetTime[msg.sender];
        if (block.timestamp < next) revert FaucetCooldownActive(msg.sender, next);

        next = block.timestamp + FAUCET_COOLDOWN;
        _nextFaucetTime[msg.sender] = next;
        _mint(msg.sender, FAUCET_AMOUNT);
        emit FaucetDripped(msg.sender, FAUCET_AMOUNT, next);
    }

    /// @notice Token decimals: 6, like real USDT and USDC.
    /// @return The decimals.
    function decimals() public pure override returns (uint8) {
        return DECIMALS;
    }

    /// @inheritdoc ITestStable
    function nextFaucetTime(address account) external view returns (uint256) {
        return _nextFaucetTime[account];
    }
}
