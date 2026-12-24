// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

interface IClaimTarget {
    function claim() external;
    function buyWithStable(address token, uint256 amount, uint256 minOut) external;
}

interface IReceiveHook {
    function onTokensReceived() external;
}

/// @notice Hostile sale token: when transferred from the presale it notifies the recipient (if it is a contract) so
///         that it can re-enter. Simulates a token with a receive hook.
contract ReentrantSaleToken is ERC20 {
    address public target;
    bool public armed;

    constructor() ERC20("Hostile", "HOST") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function arm(address target_) external {
        target = target_;
        armed = true;
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (armed && from == target) {
            armed = false; // a single notification per arming
            if (to.code.length > 0) IReceiveHook(to).onTokensReceived();
        }
    }
}

/// @notice Contract buyer: buys, claims and, on receiving tokens, tries to claim again within the
///         same transfer. Records whether the re-entry succeeded and with which error it failed.
contract ReentrantBuyer is IReceiveHook {
    IClaimTarget public immutable presale;
    uint256 public attempts;
    uint256 public reentrySucceeded;
    bytes public lastRevertData;

    constructor(address presale_) {
        presale = IClaimTarget(presale_);
    }

    function buy(address stable, uint256 amount) external {
        presale.buyWithStable(stable, amount, 0);
    }

    function claim() external {
        presale.claim();
    }

    function onTokensReceived() external {
        attempts++;
        try presale.claim() {
            reentrySucceeded++;
        } catch (bytes memory data) {
            lastRevertData = data;
        }
    }
}
