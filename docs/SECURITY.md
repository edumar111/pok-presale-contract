# Security: POK threat model

> **Disclaimer.** Portfolio project deployed **only on Sepolia**, with test USDT/USDC and no real money. **It has no third-party audit.** This document is part of a self-audit; it does not certify that the code is secure. The findings report is in [`docs/AUDIT.md`](AUDIT.md).

- **Reference commit:** `00314b224702bfe46e328a727688d8f88bee3a0c` of the private development repository, of which this repository is an English translation. The document was later updated to cover the test stablecoins (`TestStable`, [Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins)) and the 90-day buyer vesting ([Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)).
- **Date:** 2026-12-20
- **Compiler:** Solidity 0.8.24, OpenZeppelin v5 (submodule in `lib/`).
- **Audit report:** [`docs/AUDIT.md`](AUDIT.md).

## 1. Scope

| Included | Files |
|---|---|
| Token | `src/PokToken.sol` |
| Presale | `src/Presale.sol`, `src/presale/*.sol` (`PresaleConfig`, `PresalePhases`, `PresalePricing`, `PresaleLimits`, `PresaleClaim`, `PresaleBuy`, `PresaleAdmin`, `PresaleViews`), `src/libraries/PresaleMath.sol`, `src/libraries/VestingMath.sol`, `src/interfaces/*.sol` |
| Team vesting | `src/TeamVesting.sol` |
| Test stablecoins | `src/test-tokens/TestStable.sol`: 6-decimal ERC-20 with a public `faucet()` (5,000 units every 24 h per address). It has no roles or owner, and no public `mint` or `burn` ([Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins)). |
| Treasury and reserve vesting | Unmodified OpenZeppelin `VestingWallet` (not in `src/`; deployed by the deployment script). Included because it holds part of the supply. |

Out of scope: `lib/`, `test/` and the original prototype (not included in this repository). At the reference commit **neither** the deployment script (`script/`) **nor** the dApp (separate, private repository) **existed yet**; what is said about them here comes from the tokenomics, the deployment parameters and the design decisions, not from reviewing their code.

## 2. The system in one table

The whole supply (100,000,000 POK) is minted in the `PokToken` constructor, directly to each custodian ([Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution)). Distribution and rules from `docs/TOKENOMICS.md`, sections 2 and 3:

| Part | POK | Custodian | Rule enforced by the code |
|---|---|---|---|
| Presale | 30,000,000 | `Presale` | Sells at most `maxSellingAmount` in 3 phases; purchased tokens leave only through `claim()`: 20% (`TGE_BPS = 2_000`) at the TGE and the rest linear over `VESTING_DURATION = 90 days` (180 days in the first Sepolia deployment, of 2026-12-21; [Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)). |
| Treasury / ecosystem | 25,000,000 | `VestingWallet` | Start `T` (TGE), duration 730 days. |
| Liquidity | 20,000,000 | EOA | None. |
| Team | 15,000,000 | `TeamVesting` | Start `T`, `CLIFF_DURATION = 365 days`, `VESTING_DURATION = 1_095 days`. |
| Community reserve | 10,000,000 | `VestingWallet` | Start `T + 180 days`, duration 0 (timelock). |

`T` is the `claimStart` of `Presale`, which the script sets with `setClaimStart(T)` when deploying ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)).

## 3. Actors

| Actor | Who it is | What it can do |
|---|---|---|
| Buyer | Any account | `buyWithStable`, `buyWithEther` (within the window, not paused, not blacklisted, with the presale funded and within the per-wallet limits); `claim()` from the effective TGE. Uses `PokToken`'s `permit` like any holder. |
| Owner of `Presale` | The deployer EOA (`Ownable(msg.sender)`; `docs/DEPLOYMENT.md`, "Parameters") | Functions of section 6. Transferable in two steps (`Ownable2Step`). |
| Funds receiver | `fundsReceiverAddress`, immutable, set in the constructor | Receives each payment (stablecoin or ETH) in the purchase transaction itself. It has no functions in the contract. |
| Vesting beneficiaries | Owner of `TeamVesting` and of the two `VestingWallet` contracts; according to `docs/DEPLOYMENT.md`, "Parameters", the same deployer EOA | Receive the released tokens; can transfer or renounce the ownership (section 6). |
| Oracle | Chainlink ETH/USD feed at `dataFeedAddress`, immutable | Sets the price of ETH purchases. |
| Payment tokens | USDT and USDC at `usdtAddress` / `usdcAddress`, immutable; on Sepolia, `TestStable` with a public faucet | Their `transferFrom` moves the payment to the receiver. |
| External attacker | Any account or contract | Call any public function, reorder transactions (front-running), reenter from a callback, use many wallets. |

## 4. Assets

| Asset | Where it is | What protects it |
|---|---|---|
| POK owed to buyers (`totalSold - totalClaimed`) | `Presale` balance | `withdrawUnsold` only withdraws what exceeds the amount owed; `emergencyERC20Withdraw` rejects the sale token ([Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers)). |
| Each buyer's schedule (`purchased`, `claimed`) | `Presale` storage | `purchased` only grows with purchases and `claimed` only with `claim`, which delivers `vested - claimed` (`VestingMath`). |
| Unsold tokens | `Presale` balance | They only leave through `withdrawUnsold`, after `endingTime`. |
| Funds raised (stablecoins and ETH) | Funds receiver | `Presale` does not hold them: it forwards them on each purchase. Outside `Presale`, their custody depends on the receiver. |
| Supply distribution | `PokToken` constructor | Exact sum of `TOTAL_SUPPLY` or it reverts; no `mint`, no owner ([Token without owner](DESIGN_DECISIONS.md#token-without-owner)). |
| Team, treasury and reserve POK | Vesting wallets | Immutable OpenZeppelin schedule; the destination is the owner of each wallet. |

## 5. Trust assumptions and boundaries

### Chainlink oracle
- `getEtherPrice` (`PresalePricing`) requires `price > 0`, `updatedAt != 0`, age ≤ `MAX_ORACLE_STALENESS = 2 hours` and `answeredInRound >= roundId`; otherwise it reverts.
- **It assumes 8 decimals**: it converts with the constant `FEED_TO_18 = 1e10` (`PresaleMath`) and does not read the feed's `decimals()`. The feed address is immutable.
- If the oracle fails or becomes stale, only `buyWithEther`, `quoteEther` and `getEtherPrice` itself revert; stablecoin purchases and `claim` do not use it.
- Within the 2 hours, a price that deviates from the market is accepted as is: the feed is trusted.

### Payment tokens
- Only the two addresses set in the constructor are accepted; their decimals (≤ 18) are read once at deployment ([Packed storage](DESIGN_DECISIONS.md#packed-storage)).
- `safeTransferFrom` supports tokens without a return value (USDT).
- The full `amount_` is credited: the token is assumed to **charge no transfer fee**. With a fee, the receiver would get less USD than credited (a loss for the project, not for the buyer).
- On Sepolia they are test tokens with a public faucet: anyone can get them at no cost (see risk R12).

### Sale token and deployment
- `Presale` trusts that `saleTokenAddress` is `PokToken` (standard ERC-20, no fees or hooks). It does not call the token in its constructor; purchases revert while `balanceOf(presale) < maxSellingAmount` ([Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution)).
- The token address is precomputed from the nonce; the script must check that it matches the real one ([Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution)). That the TGE of `Presale` and the start of the custodians match **is not checked on-chain**: it depends on the script ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)).

### Funds receiver
- It receives the ETH through a `call` with no gas limit, inside `nonReentrant`. If the receiver reverts, **all** ETH purchases revert (`EthTransferFailed`); stablecoin purchases and `claim` are not affected. It is immutable: it cannot be changed if it fails.

### dApp (separate, private repository; not reviewed)
- It is only an interface: it holds no funds and has no permissions in the contracts. The rules it must follow are generated ABIs and addresses, `bigint` amounts and approval for the exact amount. It did not exist at the reference commit, so this document does not review its code.
- Users trust that the dApp they use points to the deployed addresses; the contracts do not depend on it.

## 6. What each privileged role can and cannot do

### `Presale`: owner (`src/presale/PresaleAdmin.sol`, inherits `Ownable2Step`, `Pausable`)

| Function | What it does | Limits enforced by the code | Worst case |
|---|---|---|---|
| `blackList(user)` | Sets `isBlacklisted[user] = true` | None: any address, at any time. It only affects purchases (`_checkBuyer`); `claim` does not consult it ([Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers)). | Prevent one or more accounts from buying, even by front-running their transaction. It cannot touch what has already been purchased. |
| `removeBlacklist(user)` | Sets `isBlacklisted[user] = false` | None. | None additional. |
| `setClaimStart(ts)` | Sets the TGE (`claimStart`) | Once only (`ClaimStartAlreadySet`); `max(endingTime, now) <= ts <= endingTime + 30 days` (`MAX_CLAIM_START_DELAY`). If it is never called, the TGE is automatic at `endingTime + 30 days`. | Delay the TGE until `endingTime + 30 days`. In the planned deployment the script uses it up when deploying ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)); if the script is interrupted before that, the owner could choose another `T` and separate the buyers' TGE from the start of team and treasury by up to 30 days. |
| `pause()` | Stops `buyWithStable` and `buyWithEther` | No time limit. It does not affect `claim`, `withdrawUnsold` or the views. `endingTime` and the end of each phase cannot be changed: the pause does not extend the sale. | Stop the sale until its end; pause and resume at will (for example, so that only certain purchases get in). Phases keep expiring during the pause. |
| `unpause()` | Resumes purchases | None. | None additional. |
| `withdrawUnsold()` | Sends the owner the POK in excess of the amount owed | Only if `block.timestamp > endingTime`; amount `balance - (totalSold - totalClaimed)`; fixed destination `msg.sender`; repeatable. | Keep all the unsold tokens (expected behavior: the unsold cap does not roll over to the next phase, `docs/TOKENOMICS.md`, section 4). It cannot touch the amount owed. |
| `emergencyERC20Withdraw(token, amount)` | Sends the owner any ERC-20 held by the contract | Reverts if `token == saleTokenAddress` (`SaleTokenNotWithdrawable`). No amount or time cap. | Keep any token sent to the contract by mistake (including stablecoins). In the normal flow `Presale` does not hold stablecoins. |
| `transferOwnership(newOwner)` (inherited from `Ownable2Step`) | Proposes a new owner (`pendingOwner`) | The change only takes effect when the proposed owner calls `acceptOwnership`. | Hand all these powers to another account. |
| `acceptOwnership()` (inherited; called by the `pendingOwner`) | Completes the transfer | Only the `pendingOwner`. | The new owner gets everything in this table. |
| `renounceOwnership()` (inherited from `Ownable`, **not overridden**) | Sets the owner to the zero address, in a single step | Only the owner. | Nobody can execute any function in this table anymore: the unsold tokens are locked in the contract forever, as is any token sent by mistake; if it was paused, purchases stay stopped until `endingTime`; if `claimStart` had not been set, the automatic TGE applies. `claim` keeps working. |

**The owner of `Presale` cannot:** mint POK; withdraw POK before `endingTime`; withdraw the amount owed to buyers; prevent `claim` (neither with the pause nor with the blacklist); delay the TGE beyond `endingTime + 30 days` or move it once set; change prices, caps, dates, per-wallet limits, receiver, oracle, payment tokens or the vesting constants (they are `immutable` or `constant`, except the cap, price and end of each phase, which are in storage but have no function that modifies them after the constructor); confiscate or reduce anyone's purchased balance; withdraw ETH (the contract has no `receive` or ETH withdrawal function: it forwards each payment).

### `TeamVesting`: owner = beneficiary (`src/TeamVesting.sol`, inherits `VestingWalletCliff` → `VestingWallet` → `Ownable`)

| Function | What it does | Limits | Worst case |
|---|---|---|---|
| `transferOwnership(newOwner)` (inherited from `Ownable`, a single step) | Changes the beneficiary | Only the owner; rejects the zero address. | Redirect everything pending to another account; with a wrong address, lose it. |
| `renounceOwnership()` (inherited) | Sets the owner to the zero address | Only the owner. | The 15,000,000 POK are locked forever (`release(token)` reverts when transferring to the zero address); any ETH it receives would be sent to the zero address with `release()`. |
| `release()`, `release(token)` | Sends the released amount to the owner | **Public**: anyone can call it, but the destination is always the owner. Immutable start, cliff and duration. | Not privileged; it is listed because the destination depends on the owner. |

The beneficiary **cannot** bring forward the cliff or the schedule, or change the start (`start` is immutable). `PokToken` offers no way to take tokens out of the wallet other than `release`.

### Treasury and reserve `VestingWallet` (OpenZeppelin, outside `src/`)
Same functions and risks as `TeamVesting` (one-step `transferOwnership`, `renounceOwnership`, public `release` to the owner), without a cliff. The reserve uses duration 0: everything is released at once at `T + 180 days`.

### `PokToken`
No privileged functions: it does not inherit from `Ownable` or `AccessControl`, and has no `mint`, `burn`, pause, blacklist or fees ([Token without owner](DESIGN_DECISIONS.md#token-without-owner)). `permit` (EIP-2612) comes from OpenZeppelin and any holder uses it on their own tokens.

### Funds receiver and oracle
They have no functions in the contracts, but ETH purchases depend on them (section 5).

## 7. Accepted risks

| # | Risk | Reason for acceptance | Source |
|---|---|---|---|
| R1 | **EOA owner.** A single key controls all the `Presale` functions of section 6; if it is compromised, the attacker gets those powers (not the balance owed). | Portfolio project on testnet; a multisig or a timelock adds deployment and operation work with no value for the demo. | `docs/TOKENOMICS.md`, decision status (owner of the presale and treasury: an EOA) |
| R2 | **Concentration in the same EOA.** According to the parameter table, the deployer EOA is the owner of `Presale` and the owner/beneficiary of team, treasury and reserve, and also receives the liquidity: it ends up controlling 70,000,000 POK as they are released. | Same reason as R1; the vesting schedules are still enforced by code. | `docs/DEPLOYMENT.md`, "Parameters" (owner / beneficiary of all contracts: the deployer EOA); `docs/TOKENOMICS.md`, section 2 |
| R3 | **Unlocked liquidity.** 20,000,000 POK go to the EOA, free from the TGE, without a custodian contract. | No extra code; the pool with locked LP tokens (option L2) remains a candidate for phase 2 of the project. | `docs/TOKENOMICS.md`, sections 1, 2 and 7; [Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution) |
| R4 | **Blacklist.** The owner can prevent any account from buying, without limit. | Moderation tool for the demo; limited to purchases, it never confiscates or blocks `claim`. | [Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers) |
| R5 | **Pause.** The owner can stop purchases with no time limit. | Emergency brake; it has no cap because it never affects `claim` and the sale ends at `endingTime` anyway. | [Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers) |
| R6 | **`setClaimStart`.** The owner chooses the TGE once, up to `endingTime + 30 days`. | The cap and the automatic TGE prevent holding tokens back indefinitely; in the deployment the script sets it. | `docs/TOKENOMICS.md`, section 3; [Bounded and automatic TGE](DESIGN_DECISIONS.md#bounded-and-automatic-tge); [One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone) |
| R7 | **Community reserve window.** Until `T + 180 days` nobody can move the 10,000,000 POK, but the EOA is its owner: if it does not transfer the ownership to the airdrop contract **before** the lock expires, it can claim them for itself. | The airdrop is a separate project (phase 2) that does not exist yet. | `docs/TOKENOMICS.md`, section 6 |
| R8 | **One-step, renounceable ownership of the vesting wallets.** A `transferOwnership` to a wrong address or a `renounceOwnership` loses whatever is pending. | OpenZeppelin's code is used unmodified. | [One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone); `TeamVesting` NatSpec |
| R9 | **`renounceOwnership` available in `Presale`.** It would lock the unsold tokens forever and, if done while paused, purchases until `endingTime`. | Inherited from OpenZeppelin; it does not affect the amount owed or `claim`. | Code (`Ownable2Step`, not overridden) |
| R10 | **TGE aligned only by the script.** If the deployment is interrupted between the custodians and `setClaimStart(T)`, the buyers' TGE can be separated by up to 30 days from that of team and treasury; if `T` has also passed, it cannot be corrected without redeploying. | No contract knows about the others; the check belongs to the deployment script, which must also call `setClaimStart(T)` before any `transferOwnership` of `Presale` ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone), step 3). | [One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone) |
| R11 | **Nonce-sensitive deployment.** A transaction from the account between the computation of the token address and its deployment breaks the precomputed address. | A factory contract was discarded to avoid adding attack surface; the script checks the address. | [Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution); `docs/TOKENOMICS.md`, section 5 |
| R12 | **Per-wallet limit that can be bypassed and stablecoins with no value.** The maximum of 5,000 USD per wallet does not prevent using many wallets, and the test USDT/USDC come from a public faucet: a single person can exhaust the cap. The `TestStable` faucet has a cap per address and period (5,000 units every 24 hours), which can be bypassed with several wallets. | Testnet with no real money; whitelist/KYC out of scope. | `docs/TOKENOMICS.md`, section 4; [Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins) |
| R13 | **Trust in the oracle.** Any positive price less than 2 hours old is accepted, with 8 decimals assumed. | Official Chainlink feed; the tolerance is twice the 1-hour heartbeat. | `docs/TOKENOMICS.md`, section 4 |
| R14 | **No third-party audit.** | It does not fit a testnet portfolio project; the self-audit takes its place. | [`docs/AUDIT.md`](AUDIT.md), section 2 |
| R15 | **1:1 parity of the stablecoins.** USDT and USDC are always credited at 1 USD, without an oracle: if the accepted stablecoin loses parity, the project sells POK below the phase price and the per-wallet limit is measured in nominal USD. Buyers lose nothing. | Testnet with test stablecoins of no value; no stablecoin oracle is added, for simplicity. | [`docs/AUDIT.md`](AUDIT.md), finding B-01 |

## 8. How to report a problem

This repository does not declare a security contact. Use this GitHub repository:

1. Preferred: a private advisory from the **Security → Report a vulnerability** tab, if it is enabled.
2. If it is not: open an issue asking for a private channel, **without** exploitation details.

Include the commit, the contract and function, the steps to reproduce it and the impact. There is no bug bounty program: this is a testnet project with no real money.
