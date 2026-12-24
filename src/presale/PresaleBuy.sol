// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {SafeERC20, IERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IPresale} from "../interfaces/IPresale.sol";
import {PresaleClaim} from "./PresaleClaim.sol";
import {PresaleLimits} from "./PresaleLimits.sol";
import {PresalePhases} from "./PresalePhases.sol";
import {PresalePricing} from "./PresalePricing.sol";

/// @title PresaleBuy
/// @notice Purchase with USDT/USDC or ETH: checks the buyer, values the payment, allocates across phases, charges.
abstract contract PresaleBuy is Pausable, PresalePricing, PresalePhases, PresaleLimits, PresaleClaim {
    using SafeERC20 for IERC20;

    /// @inheritdoc IPresale
    function buyWithStable(address tokenUsedToBuy_, uint256 amount_, uint256 minTokensOut_)
        external
        nonReentrant
        whenNotPaused
    {
        _checkBuyer();
        uint256 usdValue = _stableUsdValue(tokenUsedToBuy_, amount_);
        uint256 tokens = _processBuy(usdValue, minTokensOut_);

        IERC20(tokenUsedToBuy_).safeTransferFrom(msg.sender, fundsReceiverAddress, amount_);

        emit TokenBuy(msg.sender, tokenUsedToBuy_, amount_, usdValue, tokens, currentPhase);
    }

    /// @inheritdoc IPresale
    function buyWithEther(uint256 minTokensOut_) external payable nonReentrant whenNotPaused {
        _checkBuyer();

        uint256 usdValue = _etherUsdValue(msg.value);
        uint256 tokens = _processBuy(usdValue, minTokensOut_);

        (bool success,) = fundsReceiverAddress.call{value: msg.value}("");
        if (!success) revert EthTransferFailed();

        emit TokenBuy(msg.sender, address(0), msg.value, usdValue, tokens, currentPhase);
    }

    /// @dev Checks that precede every purchase: blacklist, time window and funding.
    function _checkBuyer() internal view {
        if (isBlacklisted[msg.sender]) revert UserBlacklisted(msg.sender);
        if (block.timestamp < startingTime) revert SaleNotStarted();
        if (block.timestamp > endingTime) revert SaleEnded();
        uint256 balance = _saleTokenBalance();
        if (balance < maxSellingAmount) revert PresaleNotFunded(balance, maxSellingAmount);
    }

    /// @dev Limits, allocation, slippage and accounting of a purchase (effects before the interaction).
    ///      `usdContributed` adds the whole `usdValue_`: the buyer pays all of it, including dust.
    function _processBuy(uint256 usdValue_, uint256 minTokensOut_) internal returns (uint256 tokens) {
        uint256 used = _checkWalletLimits(msg.sender, usdValue_);

        Quote memory q = _previewAllocation(usdValue_);
        if (q.status == QuoteStatus.SoldOut) revert SoldOut();
        if (q.status == QuoteStatus.AmountTooSmall) revert AmountTooSmall();
        tokens = q.tokens;
        if (tokens < minTokensOut_) revert InsufficientTokensOut(tokens, minTokensOut_);

        _applyAllocation(q);
        _creditTokens(msg.sender, tokens);
        _recordContribution(msg.sender, used + usdValue_);
    }
}
