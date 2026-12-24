// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {PRESALE_PHASES_COUNT} from "./interfaces/IPresale.sol";
import {PresaleAdmin} from "./presale/PresaleAdmin.sol";
import {PresaleBuy} from "./presale/PresaleBuy.sol";
import {PresaleConfig} from "./presale/PresaleConfig.sol";
import {PresalePhases} from "./presale/PresalePhases.sol";
import {PresaleViews} from "./presale/PresaleViews.sol";

/// @title Presale
/// @notice Phased presale (FCFS). Each phase has its own cap, price (USD with 6 decimals
///         per token) and deadline. A phase closes when it fills up or its deadline passes.
///         A purchase that crosses a phase boundary is split across the prices of the phases involved.
/// @dev The contract does not receive the tokens in the constructor: the supply arrives through the `PokToken`
///      distribution to the precomputed address. Purchases revert while the balance is below
///      `maxSellingAmount`. It only inherits the modules in `src/presale/` (`docs/DESIGN_DECISIONS.md`).
contract Presale is PresaleBuy, PresaleAdmin, PresaleViews {
    /// @notice Validates the parameters and sets the configuration; makes no calls to the sale token.
    /// @param saleTokenAddress_ Token being sold.
    /// @param usdtAddress_ Accepted USDT.
    /// @param usdcAddress_ Accepted USDC.
    /// @param fundsReceiverAddress_ Funds receiver.
    /// @param dataFeedAddress_ ETH/USD feed.
    /// @param maxSellingAmount_ Total for sale; must equal the sum of the caps.
    /// @param startingTime_ Presale start (cannot be in the past).
    /// @param endingTime_ Presale end.
    /// @param limits_ Minimum purchase (non-zero) and per-wallet maximum (not below the minimum),
    ///        in USD with 18 decimals.
    /// @param phases_ Cap, price and deadline of each phase (`sold` is ignored).
    constructor(
        address saleTokenAddress_,
        address usdtAddress_,
        address usdcAddress_,
        address fundsReceiverAddress_,
        address dataFeedAddress_,
        uint256 maxSellingAmount_,
        uint256 startingTime_,
        uint256 endingTime_,
        BuyLimits memory limits_,
        Phase[PRESALE_PHASES_COUNT] memory phases_
    )
        Ownable(msg.sender)
        PresaleConfig(
            saleTokenAddress_,
            usdtAddress_,
            usdcAddress_,
            fundsReceiverAddress_,
            dataFeedAddress_,
            maxSellingAmount_,
            startingTime_,
            endingTime_,
            limits_
        )
        PresalePhases(phases_, startingTime_, endingTime_, maxSellingAmount_)
    {}
}
