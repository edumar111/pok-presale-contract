// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Presale} from "src/Presale.sol";

/// @notice Hostile funds receiver: on receiving the ETH of a purchase it tries to re-enter the presale
///         (purchase with ETH, purchase with stable or claim), stores the re-entry error and accepts the ETH. It also
///         records what the presale had already written at that moment, to check the CEI order.
contract ReentrantEthReceiver {
    enum Mode {
        None,
        BuyEther,
        BuyStable,
        Claim
    }

    Presale public presale;
    Mode public mode;
    address public stable;
    bytes public lastError;
    bool public reentered;
    uint256 public totalSoldSeen;

    /// @notice Sets the target presale, the function to re-enter and the stable used in that attempt.
    function configure(Presale presale_, Mode mode_, address stable_) external {
        presale = presale_;
        mode = mode_;
        stable = stable_;
    }

    receive() external payable {
        if (mode == Mode.None || address(presale) == address(0)) return;
        totalSoldSeen = presale.totalSold();
        Mode m = mode;
        mode = Mode.None; // a single attempt per purchase
        if (m == Mode.BuyEther) {
            try presale.buyWithEther{value: msg.value}(0) {
                reentered = true;
            } catch (bytes memory err) {
                lastError = err;
            }
        } else if (m == Mode.BuyStable) {
            try presale.buyWithStable(stable, 10e6, 0) {
                reentered = true;
            } catch (bytes memory err) {
                lastError = err;
            }
        } else {
            try presale.claim() {
                reentered = true;
            } catch (bytes memory err) {
                lastError = err;
            }
        }
    }
}
