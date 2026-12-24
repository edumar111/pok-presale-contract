// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IPresale} from "../interfaces/IPresale.sol";

/// @title PresaleConfig
/// @notice Immutable parameters of the presale and their validation. Owns the `immutable`s: only the
///         constructor of the contract that declares them can assign them.
abstract contract PresaleConfig is IPresale {
    /// @inheritdoc IPresale
    address public immutable saleTokenAddress;

    /// @inheritdoc IPresale
    address public immutable usdtAddress;

    /// @inheritdoc IPresale
    address public immutable usdcAddress;

    /// @inheritdoc IPresale
    address public immutable fundsReceiverAddress;

    /// @inheritdoc IPresale
    address public immutable dataFeedAddress;

    /// @inheritdoc IPresale
    uint256 public immutable maxSellingAmount;

    /// @inheritdoc IPresale
    uint256 public immutable startingTime;

    /// @inheritdoc IPresale
    uint256 public immutable endingTime;

    /// @inheritdoc IPresale
    uint256 public immutable minBuyUsd;

    /// @inheritdoc IPresale
    uint256 public immutable maxPerWalletUsd;

    /// @dev Maximum decimals of a stablecoin: the USD value is expressed with 18.
    uint8 internal constant MAX_STABLE_DECIMALS = 18;

    /// @dev USDT decimals, read once in the constructor.
    uint8 internal immutable usdtDecimals;

    /// @dev USDC decimals, read once in the constructor.
    uint8 internal immutable usdcDecimals;

    /// @notice Validates the parameters and sets the configuration; only calls `decimals()` on USDT and USDC,
    ///         never the sale token.
    /// @param saleTokenAddress_ Token being sold.
    /// @param usdtAddress_ Accepted USDT.
    /// @param usdcAddress_ Accepted USDC.
    /// @param fundsReceiverAddress_ Funds receiver.
    /// @param dataFeedAddress_ ETH/USD feed.
    /// @param maxSellingAmount_ Total for sale.
    /// @param startingTime_ Presale start (cannot be in the past).
    /// @param endingTime_ Presale end.
    /// @param limits_ Minimum purchase (non-zero) and per-wallet maximum (not below the minimum).
    constructor(
        address saleTokenAddress_,
        address usdtAddress_,
        address usdcAddress_,
        address fundsReceiverAddress_,
        address dataFeedAddress_,
        uint256 maxSellingAmount_,
        uint256 startingTime_,
        uint256 endingTime_,
        BuyLimits memory limits_
    ) {
        uint256 minBuyUsd_ = limits_.minBuyUsd;
        uint256 maxPerWalletUsd_ = limits_.maxPerWalletUsd;
        if (
            saleTokenAddress_ == address(0) || usdtAddress_ == address(0) || usdcAddress_ == address(0)
                || fundsReceiverAddress_ == address(0) || dataFeedAddress_ == address(0)
        ) revert ZeroAddress();
        if (startingTime_ < block.timestamp) revert StartInPast();
        if (endingTime_ <= startingTime_) revert InvalidSaleWindow();
        if (maxSellingAmount_ == 0) revert ZeroMaxSellingAmount();
        if (minBuyUsd_ == 0 || maxPerWalletUsd_ < minBuyUsd_) revert InvalidBuyLimits(minBuyUsd_, maxPerWalletUsd_);

        // the stablecoins must exist at deployment; more than 18 decimals is not supported
        uint8 usdtDecimals_ = IERC20Metadata(usdtAddress_).decimals();
        if (usdtDecimals_ > MAX_STABLE_DECIMALS) revert UnsupportedDecimals(usdtDecimals_);
        uint8 usdcDecimals_ = IERC20Metadata(usdcAddress_).decimals();
        if (usdcDecimals_ > MAX_STABLE_DECIMALS) revert UnsupportedDecimals(usdcDecimals_);

        saleTokenAddress = saleTokenAddress_;
        usdtAddress = usdtAddress_;
        usdcAddress = usdcAddress_;
        fundsReceiverAddress = fundsReceiverAddress_;
        dataFeedAddress = dataFeedAddress_;
        maxSellingAmount = maxSellingAmount_;
        startingTime = startingTime_;
        endingTime = endingTime_;
        minBuyUsd = minBuyUsd_;
        maxPerWalletUsd = maxPerWalletUsd_;
        usdtDecimals = usdtDecimals_;
        usdcDecimals = usdcDecimals_;
    }

    /// @dev Sale token balance held by the contract.
    function _saleTokenBalance() internal view returns (uint256) {
        return IERC20(saleTokenAddress).balanceOf(address(this));
    }

    /// @dev The contract holds the full `maxSellingAmount`.
    function _isFunded() internal view returns (bool) {
        return _saleTokenBalance() >= maxSellingAmount;
    }

    /// @dev Reverts with `SaleNotEnded` if the presale has not ended.
    function _requireSaleEnded() internal view {
        if (block.timestamp <= endingTime) revert SaleNotEnded();
    }
}
