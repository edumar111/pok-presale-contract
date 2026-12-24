# Architecture

How the POK contracts work and why they are built this way. The figures live in [TOKENOMICS.md](TOKENOMICS.md) and the decisions in [DESIGN_DECISIONS.md](DESIGN_DECISIONS.md). This document explains them; if anything differs, those documents and the code prevail.

**Contents**
1. [The system at a glance](#1-the-system-at-a-glance)
2. [Stack](#2-stack)
3. [Repository map](#3-repository-map)
4. [Contracts](#4-contracts)
5. [Math and units](#5-math-and-units)
6. [On-chain flows](#6-on-chain-flows)
7. [Deployment](#7-deployment)
8. [Security](#8-security)
9. [Tests and CI](#9-tests-and-ci)
10. [Changing things](#10-changing-things)

## 1. The system at a glance

```mermaid
flowchart TB
    T[PokToken<br/>fixed 100M]
    P[Presale<br/>30M]
    TV[TeamVesting<br/>15M]
    TR[Treasury VestingWallet<br/>25M]
    RE[Reserve VestingWallet<br/>10M]
    L[Liquidity EOA<br/>20M]
    S[TestStable<br/>tUSDT and tUSDC]
    C[Chainlink ETH/USD]
    B[Buyer]
    T -->|mints in the constructor| P
    T --> TV
    T --> TR
    T --> RE
    T --> L
    S -->|payment| P
    C -->|price| P
    B -->|buys and claims| P
```

Three ideas hold the design together:

1. **The code guarantees the distribution.** The token constructor mints directly to the custodians. There is no moment at which a single wallet holds 100% ([Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution)).
2. **There is no backend.** All the state lives on-chain. The [dApp](https://presale.linkventas.com) only reads over RPC and proposes transactions that the user signs. If the website disappears, the contracts keep working.
3. **The contract is the authority.** A client may validate to give better messages, but every rule is enforced in Solidity.

## 2. Stack

| Layer | Technology | Why |
|---|---|---|
| Contracts | Solidity pinned to 0.8.24, OpenZeppelin v5 | Reproducible version; standard, already reviewed building blocks |
| Tooling | Foundry (`forge`, `cast`, `anvil`) | Builds, tests, deploys and simulates; the tests are Solidity too |
| Analysis | Slither, halmos | Static analysis and symbolic checks of `VestingMath` |
| Oracle | Chainlink ETH/USD | Price for purchases made with ETH |

The compiler uses `via_ir = true` and `optimizer_runs = 200` ([Compiler settings](DESIGN_DECISIONS.md#compiler-settings)).

## 3. Repository map

```
src/                 contracts
  PokToken.sol       fixed-supply token
  Presale.sol        assembles the modules; it only has a constructor
  TeamVesting.sol    team vesting with a cliff
  presale/           abstract modules of the presale
  libraries/         PresaleMath and VestingMath (pure calculations)
  interfaces/        external surface, errors and events
  test-tokens/       TestStable: tUSDT and tUSDC with a faucet
script/              Deploy.s.sol and HelperConfig.s.sol
test/                unit, fuzz, invariant, fork, integration, mocks
snapshots/           gas per scenario
deployments/         versioned record of the Sepolia deployments
docs/                technical documentation, design decisions and audit
```

## 4. Contracts

### 4.1 `PokToken`

ERC-20 with `permit` (EIP-2612). The constructor receives `recipients` and `amounts`, mints to each one and reverts with `InvalidSupply` if the sum is not exactly `TOTAL_SUPPLY`.

**It has no owner, `mint`, `burn` or pause** ([Token without owner](DESIGN_DECISIONS.md#token-without-owner)), so nobody can dilute or freeze holders. The price to pay: a mistake in the distribution means deploying again.

### 4.2 `Presale`: one contract, several modules

`Presale.sol` has no logic. It inherits from `abstract` modules, each of which owns its part of the state ([Modular presale](DESIGN_DECISIONS.md#modular-presale)):

```mermaid
flowchart BT
    Pricing[PresalePricing<br/>stablecoins and ETH to USD] --> Config[PresaleConfig<br/>immutables and validation]
    Phases[PresalePhases<br/>caps and allocation] --> Config
    Limits[PresaleLimits<br/>minimum, maximum, blacklist] --> Config
    Claim[PresaleClaim<br/>buyer vesting] --> Config
    Buy[PresaleBuy] --> Pricing
    Buy --> Phases
    Buy --> Limits
    Buy --> Claim
    Admin[PresaleAdmin] --> Phases
    Admin --> Limits
    Admin --> Claim
    Views[PresaleViews] --> Pricing
    Views --> Phases
    Views --> Limits
    Views --> Claim
    Presale[Presale] --> Buy
    Presale --> Admin
    Presale --> Views
```

On-chain it is **a single contract with a single address**. The split makes it easier to read, test and audit.

| Module | State it owns | Key idea |
|---|---|---|
| `PresaleConfig` | `immutable`: addresses, dates, limits | Validated at deployment and never changes |
| `PresalePhases` | `_phases`, `totalSold`, `currentPhase` | A purchase can cross phases |
| `PresalePricing` | — | Converts any payment to USD with 18 decimals |
| `PresaleLimits` | `isBlacklisted`, `usdContributed` | Limits are measured in USD, not in tokens |
| `PresaleClaim` | `_positions`, `totalClaimed`, `claimStart` | The purchased balance is a debt of the contract |
| `PresaleBuy` | — | Orchestrates the purchase |
| `PresaleAdmin` | — | Everything the owner can do |
| `PresaleViews` | — | Aggregated reads for clients |

**Main surface**

| Function | Who | What it does |
|---|---|---|
| `buyWithStable(token, amount, minTokensOut)` | Buyer | Buys with tUSDT or tUSDC, after an approval |
| `buyWithEther(minTokensOut)` | Buyer | Buys with ETH |
| `claim()` | Buyer | Delivers what has vested and has not been claimed |
| `quoteStable`, `quoteEther` | Anyone | Quote with a per-phase breakdown |
| `saleStatus()`, `userInfo(user)` | Anyone | The whole state in a few reads |
| `setClaimStart(ts)` | Owner | Sets the TGE once, between the end of the sale and 30 days later |
| `pause()`, `unpause()` | Owner | Only affects purchases |
| `blackList(user)`, `removeBlacklist(user)` | Owner | Only affects purchases |
| `withdrawUnsold()` | Owner | After the sale, withdraws only what exceeds the amount owed |
| `emergencyERC20Withdraw(token, amount)` | Owner | Rescues tokens sent by mistake; never POK |

**Details worth knowing**

- **Quotes and purchases share code.** Both use `_previewAllocation`, which is `view`; the purchase then writes the result with `_applyAllocation`. With the same inputs they cannot disagree ([Quotes and views](DESIGN_DECISIONS.md#quotes-and-views)).
- **Quotes return a status instead of reverting** when the sale is paused, over or sold out (`QuoteStatus`), so a client can explain the reason. They do revert with an unsupported token or without a valid price.
- **Phases advance without maintenance transactions.** Nobody "opens" phase 2: each purchase looks for the first phase that is neither full nor expired. The stored `currentPhase` may lag behind; `saleStatus()` returns the effective one.
- **`claimStart() == 0` does not mean there is no TGE.** If the owner never sets it, the effective one is `endingTime + 30 days` ([Bounded and automatic TGE](DESIGN_DECISIONS.md#bounded-and-automatic-tge)).
- **The contract does not hold funds.** Each payment goes to `fundsReceiverAddress` in the same transaction.
- **Buyers do not get a `VestingWallet` each.** One `mapping` entry per buyer avoids deploying a contract per person ([Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)).

**Packed storage ([Packed storage](DESIGN_DECISIONS.md#packed-storage)).** Reading a cold slot costs 2,100 gas, so what is used together is stored together:

```solidity
struct PhaseData { uint96 cap; uint96 sold; uint32 price; uint32 endTime; } // 256 bits
struct Position  { uint128 purchased; uint128 claimed; }                    // 256 bits
```

Externally everything is still `uint256`; writes use `SafeCast` or already validated ranges.

### 4.3 Custodians

| Custodian | Contract | Start | Duration | Effect |
|---|---|---|---|---|
| Team | `TeamVesting` | TGE | 1,095 days, 365-day cliff | 0 before the cliff; 5M at once that day; linear afterwards |
| Treasury | `VestingWallet` | TGE | 730 days | Linear |
| Reserve | `VestingWallet` | TGE + 180 days | 0 | Everything at once: it works as a timelock |

`TeamVesting` exists because OpenZeppelin's `VestingWalletCliff` is `abstract`: it only makes it concrete and sets the constants.

- `release(token)` is **public**, but the destination is always `owner()`.
- The `owner` is the beneficiary and can change it with `transferOwnership`, **in a single step**: a wrong address loses whatever is pending.
- `Presale`, in contrast, uses `Ownable2Step`: the new owner must accept.
- **The cliff does not delay the schedule.** Vesting runs from the TGE; that is why 12/36 of the total is released on day 365.

### 4.4 `TestStable`

tUSDT and tUSDC, with 6 decimals like the real ones. The only issuance is `faucet()`: 5,000 units every 24 hours per address. No owner ([Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins)).

## 5. Math and units

Most DeFi bugs are unit bugs. These are the units of the project:

| Value | Decimals | Example |
|---|---|---|
| POK, ETH | 18 | 1 POK = `1e18` |
| tUSDT, tUSDC | 6 | 2,000 tUSDT = `2_000e6` |
| Internal USD value | 18 | 10 USD = `10e18` |
| Phase price | 6 | 0.010 USD = `10_000` |
| Chainlink feed | 8 | 2,000 USD = `2_000e8` |
| Percentages | basis points | 20% = `2_000` out of `10_000` |

**From payment to tokens**

```
stable → USD:   amount × 10^(18 − decimals)
ETH → USD:      wei × price18 / 1e18
USD → tokens:   usd18 × 1e6 / price6
```

2,000 tUSDT in phase 1: `2000e18 × 1e6 / 10_000 = 200_000e18`, that is, 200,000 POK.

**Buyer vesting** (`VestingMath.vested`)

```
if elapsed ≥ duration → total
atTge     = total × 2000 / 10000
vested    = atTge + (total − atTge) × elapsed / duration
claimable = vested − claimed
```

With 200,000 POK after 45 days: `40,000 + 160,000 × 45/90 = 120,000`.

**Rounding rules.** Multiply before dividing, and always round in favor of the protocol: tokens down, cost up. Nobody can profit from repeating tiny purchases. When vesting ends, `total` is returned directly, with no leftovers.

## 6. On-chain flows

### 6.1 Purchase with a stablecoin

```mermaid
sequenceDiagram
    actor U as Buyer
    participant S as tUSDT
    participant P as Presale
    participant R as Receiver
    U->>S: approve(presale, exact amount)
    U->>P: buyWithStable(tUSDT, amount, minTokensOut)
    P->>P: _checkBuyer: blacklist, dates, funding
    P->>P: values the payment in USD and checks limits
    P->>P: allocates across phases and checks the minimum
    P->>P: writes phases, position and accumulated USD
    P->>S: safeTransferFrom(buyer, receiver, amount)
    S->>R: tUSDT
    P-->>U: TokenBuy event
```

The order is **checks-effects-interactions**: check, write, and only then call another contract. If the external call tried to reenter, it would find the state already updated. `nonReentrant` is a second barrier.

**With ETH** three things change: there is no `approve`, the price comes from Chainlink, and the payment is forwarded with `call`. The price is rejected if it is ≤ 0, if it is more than 2 hours old, or if the round is an earlier one.

**`minTokensOut`** protects against a worse result between the quote and the execution: because another purchase used up the cheap phase, or because the price of ETH changed.

### 6.2 Life of the sale

```mermaid
stateDiagram-v2
    [*] --> NotStarted
    NotStarted --> OnSale: startingTime
    OnSale --> SoldOut: the three caps are sold
    OnSale --> Ended: endingTime
    SoldOut --> Ended: endingTime
    Ended --> TGE: claimStart
    TGE --> FullyVested: 90 days
```

Pausing blocks purchases but **does not stop the clock**: phases keep expiring. Even if it sells out early, the TGE is not brought forward.

### 6.3 Claim

`claim()` computes what has vested, subtracts what has been claimed, updates the accounting and transfers. It checks neither the pause nor the blacklist, **on purpose**: the owner cannot block what has already been bought ([Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers)).

The invariant behind it:

```
POK balance of Presale ≥ totalSold − totalClaimed
```

`withdrawUnsold()` only withdraws the excess, and `emergencyERC20Withdraw` rejects POK.

## 7. Deployment

The problem: the presale needs the token address, and the token needs the presale address in order to mint to it. It can be solved because the address of a contract created by an account **depends only on the account and its nonce**, so it can be computed beforehand:

```mermaid
flowchart LR
    A[HelperConfig<br/>stablecoins and feed] --> B[Read the nonce and compute<br/>the token address]
    B --> C[TeamVesting]
    C --> D[Treasury]
    D --> E[Reserve]
    E --> F[Presale<br/>with the computed address]
    F --> G[PokToken<br/>mints to everyone]
    G --> H[setClaimStart]
    H --> I[_check<br/>addresses, dates and balances]
```

- Between the computation and the token deployment, the deployer **cannot send anything else**.
- `Presale` does not call the token in its constructor. Purchases revert with `PresaleNotFunded` while it is missing tokens.
- `setClaimStart` aligns the buyers' TGE with the start of the custodians ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)).

Rules, parameters and commands are in [DEPLOYMENT.md](DEPLOYMENT.md).

## 8. Security

| Threat | Defense |
|---|---|
| Reentrancy | Checks-effects-interactions and `nonReentrant` |
| Stale or invalid ETH price | `MAX_ORACLE_STALENESS`, sign and round |
| Worse price at execution | `minTokensOut` |
| Tokens that do not return a `bool` (USDT) | `SafeERC20` |
| Owner taking what is owed | Bounded `withdrawUnsold` and non-rescuable POK |
| Owner withholding the TGE | 30-day cap and automatic TGE |

**Accepted limits:**

- A single EOA owns everything and is its beneficiary. Over time it controls 70M POK.
- The 20M of liquidity are not locked.
- The per-wallet maximum can be bypassed by using several wallets.
- Stablecoins are always valued at 1 USD.
- There is no third-party audit.

The full list is in [SECURITY.md](SECURITY.md) and the findings are in [AUDIT.md](AUDIT.md).

**What would change in production?** A multisig and a timelock as owner, separate beneficiaries, locked liquidity, oracle monitoring, an external audit and legal advice. This repository stays on testnet.

## 9. Tests and CI

| Type | Question it answers |
|---|---|
| Unit | Does this specific case give the expected result? |
| Fuzz | Does it hold for 1,000 random inputs? |
| Invariant | Does it always hold after random sequences of actions? |
| Fork | Does it work with the real Chainlink feed on Sepolia? |
| Integration | Does the script deploy the right system? |

**The invariants are the best description of the system** (`test/invariant/InvariantsBase.t.sol`):

| | It is always true that |
|---|---|
| I1 | The sum of everyone's purchases is `totalSold` |
| I2 | Never more than the cap is sold, per phase or in total |
| I3 | The presale balance covers what is owed |
| I4 | Nobody claims more than they bought |
| I5 | The current phase never goes back |
| I6 | The POK supply is constant |
| I7 | The presale holds neither ETH nor stablecoins |

CI runs on `main` with two jobs: contracts (format, build, tests, gas, coverage, Slither) and Sepolia fork, which is skipped when there is no RPC secret. It requires at least 95% line and branch coverage per contract.

## 10. Changing things

| To… | Change | Remember |
|---|---|---|
| Change a price or a cap | `docs/TOKENOMICS.md`, the parameters in `docs/DEPLOYMENT.md`, `script/Deploy.s.sol` | The caps must add up to 30M. It needs a new deployment |
| Add a function to the presale | The module that owns that state, and its interface | Tests and gas snapshot |
| Add an error | `src/interfaces/IPresaleErrors.sol` | No contract prefix ([Custom errors](DESIGN_DECISIONS.md#custom-errors)) |
| Make a lasting decision | `docs/DESIGN_DECISIONS.md` | State what was rejected and what it costs |

**Deployed contracts are not upgradeable.** There is no proxy: a change in Solidity is another deployment with new addresses.
