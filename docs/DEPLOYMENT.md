# Deployment

How to deploy the system with Foundry on Anvil and on Sepolia. **Testnet only**: `HelperConfig` reverts on any other network.

## Order

The custodians must exist before the token, and `Presale` needs the token address ([Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution)):

1. `HelperConfig` deploys the test stablecoins (and, on Anvil, a simulated ETH/USD feed).
2. Read the deployer's nonce and **precompute the token address**: `vm.computeCreateAddress(deployer, nonce + 4)`, where 4 is the number of deployments before the token.
3. Deploy `TeamVesting`, the treasury `VestingWallet` and the reserve `VestingWallet`.
4. Deploy `Presale` pointing to the precomputed address.
5. Deploy `PokToken` with `recipients` and `amounts`: it mints directly to each custodian.
6. Call `setClaimStart` with the TGE ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)).
7. Check addresses, start dates and balances. If anything does not match, the script reverts.

Nothing else may use the deployer's nonce between steps 2 and 5.

## Files

- `script/HelperConfig.s.sol`: configuration by `block.chainid`. On Anvil and Sepolia it deploys the two test stablecoins with a faucet (`TestStable`: tUSDT and tUSDC, [Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins)). Anvil also gets a `MockAggregator`; Sepolia uses Chainlink's ETH/USD feed.
- `script/Deploy.s.sol`: the order above. It returns the addresses so that `test/integration/Deploy.t.sol` can run it, and `run()` logs them with `console2` together with the times (do not use `-q` if you want to see them).
- `deployments/sepolia.json`: addresses, hashes, blocks and schedule of the current deployment. Previous ones are in `deployments/history/`.

## Parameters

Values the code receives. Their rationale is in [TOKENOMICS.md](TOKENOMICS.md).

| Contract | Parameter | Value |
|---|---|---|
| `PokToken` | Distribution in the constructor | Presale 30M, treasury 25M, liquidity (EOA) 20M, team 15M, reserve 10M |
| `Presale` | `phases[i].cap` | 10M POK each |
| `Presale` | `phases[i].price` | `10_000`, `15_000`, `20_000` |
| `Presale` | Start of phase 1 | 15 minutes after deployment (`START_DELAY`, script parameter) |
| `Presale` | Duration of each phase | 30 days in the public Sepolia demo (`PHASE_DURATION=2592000`); the script defaults to 7 days |
| `Presale` | Ranges accepted by the constructor ([Packed storage](DESIGN_DECISIONS.md#packed-storage)) | `cap` ≤ 2^96 − 1, `price` ≤ 2^32 − 1, `endTime` ≤ 2^32 − 1; none of the values above comes close |
| `Presale` | `minBuyUsd`, `maxPerWalletUsd` | `10e18`, `5_000e18` (10 USD and 5,000 USD, with 18 decimals) |
| `Presale` | `MAX_ORACLE_STALENESS` | `2 hours` (constant, not passed to the constructor) |
| `Presale` | `TGE_BPS`, `VESTING_DURATION` | `2_000`, `90 days` (constants, not passed to the constructor; [Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)) |
| `Presale` | `MAX_CLAIM_START_DELAY` | `30 days` (constant): cap of `setClaimStart`, and automatic TGE if the owner does not set it |
| `Presale` | `claimStart` (TGE) | `T` in `[endingTime, endingTime + 30 days]`, set by the script with `setClaimStart(T)` at deployment. By default `T = endingTime` (`TGE_DELAY = 0`, script parameter) |
| `TeamVesting` | Start, cliff, duration | `T` (TGE), 365 days, 1,095 days |
| Treasury `VestingWallet` | Start, duration | `T` (TGE), 730 days |
| Reserve `VestingWallet` | Start, duration | `T + 180 days`, 0 |
| `TestStable` | `FAUCET_AMOUNT` | `5_000e6` (5,000 units with 6 decimals per call; constant) |
| `TestStable` | `FAUCET_COOLDOWN` | `24 hours` (constant): wait per address between two calls to `faucet()` |
| All | Owner / beneficiary / `fundsReceiver` | The deploying EOA |

Set through environment variables, in seconds:

| Variable | Default | What it controls |
|---|---|---|
| `START_DELAY` | 900 (15 minutes) | From deployment to opening; the default is also the minimum outside Anvil |
| `PHASE_DURATION` | 604800 (7 days) | Duration of each phase |
| `TGE_DELAY` | 0 | From the end of the sale to the TGE |

## Rules

- Use a key created for testing, with no real funds. The recommended way is a `cast wallet` keystore with `--account` and `--sender`. The script also accepts `PRIVATE_KEY` from the environment. Never write the key to a file, `.env` included, or print it.
- `PRIVATE_KEY` takes precedence over `--account --sender`, without warning. With a keystore, run `unset PRIVATE_KEY` first and check that `.env` does not define it: Foundry loads that file, so `unset` alone would not be enough.
- **Always Anvil first.** Before Sepolia, simulate without `--broadcast` and review the addresses and the estimated gas.
- **On real networks, always `--slow`.** Forge then waits for each receipt and stops if a transaction fails. Without it, if `Presale` reverts on-chain (for example with `StartInPast`, because sending took longer than `START_DELAY`), the token would still be deployed and would mint the presale's 30M to an address without code. The script's address check only protects the simulation.
- If sending fails before any transaction goes out (for example, for lack of funds), start again with `--start-fresh`, not `--resume`: resuming reuses the start time of the previous simulation.
- `--verify` needs `ETHERSCAN_API_KEY`. Check that all seven contracts are verified: the two `TestStable`, `TeamVesting`, the two `VestingWallet`, `Presale` and `PokToken`.
- `broadcast/` is not versioned.
- **After deploying, do not touch any file in `src/`, not even a comment**: the metadata hash would change and the code would no longer be an exact match of what is verified.

## Sepolia

```bash
cast wallet import pok-deployer --interactive   # once: stores the key encrypted
unset PRIVATE_KEY
export DEPLOYER=$(cast wallet address --account pok-deployer)

# simulation
PHASE_DURATION=2592000 forge script script/Deploy.s.sol --rpc-url sepolia --account pok-deployer --sender $DEPLOYER

# deployment and verification
PHASE_DURATION=2592000 forge script script/Deploy.s.sol --rpc-url sepolia --account pok-deployer --sender $DEPLOYER --broadcast --verify --slow
```

`sepolia` resolves to `SEPOLIA_RPC_URL`; Foundry loads `.env` from the repository root.

Afterwards: record the deployment in `deployments/sepolia.json`, move the previous one to `deployments/history/`, and run a smoke test (faucet, approval, purchase and, after the TGE, claim).

## Local walkthrough on Anvil

It uses two Anvil accounts: **0** deploys and **1** buys. With a single account the payment would come back to you and you would not notice it.

**Terminal 1**
```bash
anvil
```

**Terminal 2**, from the repository root
```bash
export OWNER=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
export BUYER=0x70997970C51812dc3A010C7d01b50e0d17dc79C8
export USDT=0x5FbDB2315678afecb367f032d93F642f64180aa3
export PRESALE=0x0165878A594ca255338adfa4d48449f69242Eb8F
export POK=0xa513E6E4b8f2a923D98304ec87F64353C4D5C853
export TEAM=0xCf7Ed3AccA5a467e9e704C703E8D87F634fB0Fc9

PRIVATE_KEY=0 START_DELAY=900 PHASE_DURATION=604800 TGE_DELAY=0 forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast --unlocked --sender $OWNER

cast rpc evm_increaseTime 900
cast rpc evm_mine
```

The addresses are always these if Anvil has just been started and you deploy only once. `--unlocked` lets you sign without keys because Anvil controls its own accounts.

**Buy with 2,000 tUSDT**
```bash
cast send $USDT 'faucet()' --unlocked --from $BUYER
cast send $USDT 'approve(address,uint256)' $PRESALE 2000000000 --unlocked --from $BUYER
cast call $PRESALE 'purchased(address)(uint256)' $BUYER       # 0: approving is not buying
cast send $PRESALE 'buyWithStable(address,uint256,uint256)' $USDT 2000000000 198000000000000000000000 --unlocked --from $BUYER
cast call $PRESALE 'purchased(address)(uint256)' $BUYER       # 200000e18
cast call $USDT 'balanceOf(address)(uint256)' $OWNER          # the receiver was paid 2000e6
```

The third argument is `minTokensOut`: 200,000 POK minus 1%.

**Travel to the TGE and claim**
```bash
TGE=$(cast call $PRESALE 'claimStart()(uint256)' | awk '{print $1}')

cast rpc evm_setNextBlockTimestamp $TGE && cast rpc evm_mine
cast call $PRESALE 'claimable(address)(uint256)' $BUYER       # 40000e18

cast rpc evm_setNextBlockTimestamp $((TGE + 3888000)) && cast rpc evm_mine
cast call $PRESALE 'claimable(address)(uint256)' $BUYER       # 120000e18 after 45 days
cast send $PRESALE 'claim()' --unlocked --from $BUYER

cast rpc evm_setNextBlockTimestamp $((TGE + 7776000)) && cast rpc evm_mine
cast send $PRESALE 'claim()' --unlocked --from $BUYER
cast call $POK 'balanceOf(address)(uint256)' $BUYER           # 200000e18
```

**Reach the team cliff**
```bash
cast rpc evm_setNextBlockTimestamp $((TGE + 31536000)) && cast rpc evm_mine
cast call $TEAM 'releasable(address)(uint256)' $POK           # 5000000e18
```

**Common problems**

| Symptom | Cause and fix |
|---|---|
| `contract source info format must be…` | You ran the script from another folder. Run it from the repository root |
| The addresses above have no code | You deployed twice. Restart `anvil` and deploy once |
| ETH purchases fail with `StaleOraclePrice` | The simulated feed is not updated: it expires after 2 hours of chain time. Refresh it with `set`, pay with tUSDT, or deploy again |
| You cannot go back to an earlier date | The clock only moves forward. Restart `anvil` |
