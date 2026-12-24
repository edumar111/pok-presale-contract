// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {VestingWallet} from "@openzeppelin/contracts/finance/VestingWallet.sol";
import {PokToken} from "../src/PokToken.sol";
import {Presale} from "../src/Presale.sol";
import {TeamVesting} from "../src/TeamVesting.sol";
import {IPresale} from "../src/interfaces/IPresale.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

/// @title Deploy
/// @notice Deploys the system with an atomic distribution and a precomputed token address (`docs/DESIGN_DECISIONS.md`).
/// @dev Order: team, treasury, reserve, presale, token, `setClaimStart`. Nothing consumes a deployer nonce
///      between computing the address and deploying the token. The key comes from `PRIVATE_KEY` or from
///      `--account --sender`; it is never printed. `run()` logs addresses and times (unix, seconds) with `console2`
///      once `_check` passes; it does not print the key or the RPC. With `-q` the log is not visible.
///      On real networks ALWAYS run with `--slow`: forge waits for each receipt before sending the next
///      transaction and stops if one fails. Without `--slow` the transactions are sent in a burst: the start
///      time is computed in the simulation, and if sending takes longer than `startDelay` the `Presale` reverts
///      on-chain with `StartInPast` while the `PokToken` (which mints the full distribution) may still confirm and
///      leave 30M POK at an address with no code. `startDelay` has a minimum outside Anvil to reduce that risk.
contract Deploy is Script {
    /// @notice The actual token address does not match the precomputed one.
    error TokenAddressMismatch(address expected, address actual);

    /// @notice The TGE falls outside `[endingTime, endingTime + MAX_CLAIM_START_DELAY]`.
    error TgeOutOfRange(uint256 tge, uint256 min, uint256 max);

    /// @notice Outside Anvil, `startDelay` is below the minimum (the default value).
    error StartDelayTooShort(uint256 startDelay, uint256 min);

    /// @notice A recipient's balance (or the total supply) does not match its allocation.
    error AllocationMismatch(address holder, uint256 actual, uint256 expected);

    /// @notice The local TGE limit constant differs from `Presale.MAX_CLAIM_START_DELAY`.
    error ClaimDelayMismatch(uint256 actual, uint256 expected);

    /// @notice A custodian's start does not match the presale TGE.
    error StartMismatch(address custodian, uint256 actual, uint256 expected);

    /// @notice There is no key (`PRIVATE_KEY`) and no `--sender`: the deployer would be forge's default sender.
    error MissingDeployer();

    /// @notice Configurable timing parameters (the demo uses phases lasting hours).
    /// @param startDelay Seconds from now until the presale starts.
    /// @param phaseDuration Duration of each of the three phases, in seconds.
    /// @param tgeDelay Seconds between the end of the presale and the TGE.
    struct DeployParams {
        uint256 startDelay;
        uint256 phaseDuration;
        uint256 tgeDelay;
    }

    /// @notice Contracts and data resulting from the deployment.
    struct Deployment {
        PokToken token;
        Presale presale;
        TeamVesting team;
        VestingWallet treasury;
        VestingWallet reserve;
        address usdt;
        address usdc;
        address ethUsdFeed;
        address deployer;
        address predictedToken;
        uint256 startingTime;
        uint256 endingTime;
        uint256 tge;
    }

    // Distribution (docs/DEPLOYMENT.md, "Parameters")
    uint256 internal constant PRESALE_ALLOCATION = 30_000_000 ether;
    uint256 internal constant TREASURY_ALLOCATION = 25_000_000 ether;
    uint256 internal constant LIQUIDITY_ALLOCATION = 20_000_000 ether;
    uint256 internal constant TEAM_ALLOCATION = 15_000_000 ether;
    uint256 internal constant RESERVE_ALLOCATION = 10_000_000 ether;

    // Phases (docs/DEPLOYMENT.md, "Parameters")
    uint256 internal constant PHASES = 3;
    uint256 internal constant PHASE_CAP = 10_000_000 ether;
    uint256 internal constant PHASE_1_PRICE = 10_000;
    uint256 internal constant PHASE_2_PRICE = 15_000;
    uint256 internal constant PHASE_3_PRICE = 20_000;
    uint256 internal constant MIN_BUY_USD = 10e18;
    uint256 internal constant MAX_PER_WALLET_USD = 5_000e18;

    // Vesting (docs/DEPLOYMENT.md, "Parameters")
    uint64 internal constant TREASURY_DURATION = 730 days;
    uint64 internal constant RESERVE_DELAY = 180 days;
    uint64 internal constant RESERVE_DURATION = 0;

    /// @dev Mirror of `PresaleClaim.MAX_CLAIM_START_DELAY` (public, but reading it needs an instance, and the script
    ///      validates before deploying). `_check` compares both; `setClaimStart` enforces it anyway.
    uint256 internal constant MAX_TGE_DELAY = 30 days;

    // Contracts deployed before the token: team, treasury, reserve and presale.
    uint256 internal constant DEPLOYS_BEFORE_TOKEN = 4;

    // Default values for the environment-based configuration
    uint256 internal constant DEFAULT_PHASE_DURATION = 7 days;
    uint256 internal constant DEFAULT_START_DELAY = 15 minutes;
    uint256 internal constant DEFAULT_TGE_DELAY = 0;

    uint256 internal constant ANVIL_CHAIN_ID = 31337;

    /// @dev Total token supply (docs/DEPLOYMENT.md, "Parameters").
    uint256 internal constant TOTAL_SUPPLY = 100_000_000 ether;

    /// @notice `forge script` entry point: reads the key and timings from the environment and deploys.
    /// @return The full deployment.
    function run() external returns (Deployment memory) {
        uint256 pk = vm.envOr("PRIVATE_KEY", uint256(0));
        address deployer = pk != 0 ? vm.rememberKey(pk) : msg.sender;
        if (deployer == DEFAULT_SENDER) revert MissingDeployer();

        DeployParams memory p = DeployParams({
            startDelay: vm.envOr("START_DELAY", DEFAULT_START_DELAY),
            phaseDuration: vm.envOr("PHASE_DURATION", DEFAULT_PHASE_DURATION),
            tgeDelay: vm.envOr("TGE_DELAY", DEFAULT_TGE_DELAY)
        });
        Deployment memory d = deploy(deployer, p);
        _log(d, p);
        return d;
    }

    /// @notice Deploys and wires the system; the owner and beneficiaries are `deployer`.
    /// @param deployer EOA that signs (broadcast) and receives the liquidity.
    /// @param p Deployment timings.
    /// @return d Resulting addresses and times.
    function deploy(address deployer, DeployParams memory p) public returns (Deployment memory d) {
        // Outside Anvil the minimum delay is the default value; it is checked before reading the configuration.
        if (block.chainid != ANVIL_CHAIN_ID && p.startDelay < DEFAULT_START_DELAY) {
            revert StartDelayTooShort(p.startDelay, DEFAULT_START_DELAY);
        }

        // The test stablecoins (and the mock feed on Anvil) consume deployer nonces: deploy them before reading it.
        HelperConfig.NetworkConfig memory cfg = new HelperConfig().getConfig(deployer);

        d.deployer = deployer;
        d.usdt = cfg.usdt;
        d.usdc = cfg.usdc;
        d.ethUsdFeed = cfg.ethUsdFeed;

        d.startingTime = block.timestamp + p.startDelay;
        d.endingTime = d.startingTime + PHASES * p.phaseDuration;
        d.tge = d.endingTime + p.tgeDelay;
        uint256 maxTge = d.endingTime + MAX_TGE_DELAY;
        if (d.tge > maxTge) revert TgeOutOfRange(d.tge, d.endingTime, maxTge);

        d.predictedToken = vm.computeCreateAddress(deployer, vm.getNonce(deployer) + DEPLOYS_BEFORE_TOKEN);

        vm.startBroadcast(deployer);
        d.team = new TeamVesting(deployer, uint64(d.tge));
        d.treasury = new VestingWallet(deployer, uint64(d.tge), TREASURY_DURATION);
        d.reserve = new VestingWallet(deployer, uint64(d.tge) + RESERVE_DELAY, RESERVE_DURATION);
        d.presale = new Presale(
            d.predictedToken,
            d.usdt,
            d.usdc,
            deployer,
            d.ethUsdFeed,
            PRESALE_ALLOCATION,
            d.startingTime,
            d.endingTime,
            IPresale.BuyLimits(MIN_BUY_USD, MAX_PER_WALLET_USD),
            _phases(d.startingTime, p.phaseDuration)
        );
        _beforeTokenDeploy(deployer);
        d.token = _deployToken(d, deployer);
        d.presale.setClaimStart(d.tge);
        vm.stopBroadcast();

        _check(d);
    }

    /// @dev Empty hook: it only lets a test alter the nonce between the presale and the token.
    function _beforeTokenDeploy(address deployer) internal virtual {}

    function _deployToken(Deployment memory d, address deployer) private returns (PokToken) {
        address[] memory recipients = new address[](5);
        recipients[0] = address(d.presale);
        recipients[1] = address(d.treasury);
        recipients[2] = deployer;
        recipients[3] = address(d.team);
        recipients[4] = address(d.reserve);
        uint256[] memory amounts = new uint256[](5);
        amounts[0] = PRESALE_ALLOCATION;
        amounts[1] = TREASURY_ALLOCATION;
        amounts[2] = LIQUIDITY_ALLOCATION;
        amounts[3] = TEAM_ALLOCATION;
        amounts[4] = RESERVE_ALLOCATION;
        return new PokToken(recipients, amounts);
    }

    function _phases(uint256 start, uint256 duration) private pure returns (IPresale.Phase[3] memory ph) {
        ph[0] = IPresale.Phase(PHASE_CAP, PHASE_1_PRICE, start + duration, 0);
        ph[1] = IPresale.Phase(PHASE_CAP, PHASE_2_PRICE, start + 2 * duration, 0);
        ph[2] = IPresale.Phase(PHASE_CAP, PHASE_3_PRICE, start + 3 * duration, 0);
    }

    /// @dev Only `console2.log` and `view` reads: sends no transactions and consumes no nonce.
    function _log(Deployment memory d, DeployParams memory p) private view {
        console2.log("== POK presale deployment ==");
        console2.log("chainId:", block.chainid);
        console2.log("deployer:", d.deployer);
        console2.log("tUSDT:", d.usdt);
        console2.log("tUSDC:", d.usdc);
        console2.log("feed ETH/USD:", d.ethUsdFeed);
        console2.log("TeamVesting:", address(d.team));
        console2.log("treasury (VestingWallet):", address(d.treasury));
        console2.log("reserve (VestingWallet):", address(d.reserve));
        console2.log("Presale:", address(d.presale));
        console2.log("PokToken:", address(d.token));
        console2.log("precomputed token:", d.predictedToken);
        console2.log("startingTime:", d.startingTime);
        console2.log("endingTime:", d.endingTime);
        console2.log("TGE:", d.tge);
        console2.log("reserve start:", d.reserve.start());
        console2.log("startDelay:", p.startDelay);
        console2.log("phaseDuration:", p.phaseDuration);
        console2.log("tgeDelay:", p.tgeDelay);
    }

    function _check(Deployment memory d) private view {
        if (address(d.token) != d.predictedToken) revert TokenAddressMismatch(d.predictedToken, address(d.token));
        if (d.presale.saleTokenAddress() != address(d.token)) {
            revert TokenAddressMismatch(address(d.token), d.presale.saleTokenAddress());
        }
        uint256 limit = d.presale.MAX_CLAIM_START_DELAY();
        if (limit != MAX_TGE_DELAY) revert ClaimDelayMismatch(MAX_TGE_DELAY, limit);

        if (d.presale.claimStart() != d.tge) revert StartMismatch(address(d.presale), d.presale.claimStart(), d.tge);
        if (d.team.start() != d.tge) revert StartMismatch(address(d.team), d.team.start(), d.tge);
        if (d.treasury.start() != d.tge) revert StartMismatch(address(d.treasury), d.treasury.start(), d.tge);
        uint256 reserveTge = d.reserve.start() - RESERVE_DELAY;
        if (reserveTge != d.tge) revert StartMismatch(address(d.reserve), reserveTge, d.tge);

        _checkBalance(d.token, address(d.presale), PRESALE_ALLOCATION);
        _checkBalance(d.token, address(d.treasury), TREASURY_ALLOCATION);
        _checkBalance(d.token, d.deployer, LIQUIDITY_ALLOCATION);
        _checkBalance(d.token, address(d.team), TEAM_ALLOCATION);
        _checkBalance(d.token, address(d.reserve), RESERVE_ALLOCATION);
        if (d.token.totalSupply() != TOTAL_SUPPLY) {
            revert AllocationMismatch(address(d.token), d.token.totalSupply(), TOTAL_SUPPLY);
        }
    }

    function _checkBalance(PokToken token, address holder, uint256 expected) private view {
        uint256 actual = token.balanceOf(holder);
        if (actual != expected) revert AllocationMismatch(holder, actual, expected);
    }
}
