# Code review

> Part of a **self-audit**, not a third-party audit. Sepolia-only project, no real money. This review does not certify that the code is secure: it documents what was checked, how, and with what result. The final report is in `docs/AUDIT.md`.

> **Later change (2026-12-23).** Buyer vesting went from 180 to 90 days (`PresaleClaim.VESTING_DURATION`, [Buyer vesting](../DESIGN_DECISIONS.md#buyer-vesting)). This document describes the code reviewed at the time, with 180 days, and is not rewritten. The change came later and is not part of the commit given below.

- **Reviewed commit:** `bd9ea290b71195042f7ac012a23476a969f8476f` of the private development repository. `src/` had not changed since the end of the gas optimization phase, so the conclusions also hold for the commit of the threat model (`docs/SECURITY.md`) and for that of the static analysis (`508001670d…`).
- **Date:** 2026-12-20
- **Scope:** all of `src/`, 1,388 lines in 17 files (`wc -l`): `PokToken.sol` (37), `Presale.sol` (58), `TeamVesting.sol` (33), `interfaces/` (505), `libraries/` (101), `presale/` (654). `VestingWallet` and `VestingWalletCliff` from OpenZeppelin 5.7.0 are included because they hold supply. Out of scope: `lib/` (except those two), `test/`, `script/` (empty in this commit), the dApp (did not exist yet) and the original prototype (not included in this repository).
- **Tools:** Foundry 1.10.1 (Solidity 0.8.24, `via_ir`, EVM `cancun`); halmos 0.3.3 (section 5). Slither had already been run in the static analysis (`findings-triage.md`); it is not repeated here.
- **How to read the references:** `file:line` of the reviewed commit; lines that have moved since then point to the current code. "Demonstrated" = a Foundry test executes it (existing or written during this review); "reasoned" = code reading only.

## Contents

1. Security checklist per contract
2. Review areas
3. The 9 targeted attacks
4. Attempts to break each invariant
5. halmos on `VestingMath`
6. Findings
7. Limitations

Proofs of concept (PoC): the permanent ones are in `test/unit/ReentrancyEth.t.sol` (with the mock `test/mocks/ReentrantEthReceiver.sol`) and `test/fuzz/VestingMath.halmos.t.sol`. The temporary ones were run in a file `test/unit/AuditPoC.t.sol` that was deleted after recording the result (all passed); their content is described at each point with the prefix **PoC-T**.

State of the repository at the end (commands run locally): `forge fmt --check` with no differences; `forge build` successful; `forge test`: 440 tests pass, 0 fail, 1 skipped (the fork test, without `SEPOLIA_RPC_URL`). `forge snapshot --check --tolerance 2 --match-path 'test/unit/*' --no-match-test 'testFuzz'` (the CI command) exits with 0: the three lines for the new tests in `ReentrancyEth.t.sol` were added to `.gas-snapshot` and no existing measurement changed.

### What each contract assumes about the others

| Contract | Assumes |
|---|---|
| `PokToken` | Nothing about the custodians: only that `recipients`/`amounts` add up to `TOTAL_SUPPLY` and that no address is zero (`src/PokToken.sol:28-35`). The script precomputes the addresses. |
| `Presale` | That `saleTokenAddress` is a standard ERC-20 with no fees or hooks and that it will receive at least `maxSellingAmount` (otherwise it does not sell: `src/presale/PresaleBuy.sol:50-51`); that USDT/USDC are worth 1 USD and charge no fee (`src/presale/PresalePricing.sol:27-33`); that the feed has 8 decimals (`src/libraries/PresaleMath.sol:13,72-74`); that the funds receiver accepts ETH (`src/presale/PresaleBuy.sol:39-40`). It knows nothing about `TeamVesting` or the `VestingWallet` contracts. |
| `TeamVesting` / `VestingWallet` | That they receive their share from the `PokToken` constructor and that `startTimestamp` is the `claimStart` of `Presale` ([One TGE for everyone](../DESIGN_DECISIONS.md#one-tge-for-everyone)). Nothing checks this on-chain (risk R10 in `docs/SECURITY.md`). |

---

## 1. Security checklist applied to each contract

Result: **Pass**, **Fail** (with a finding), **Accepted** (risk in `docs/SECURITY.md`, section 7), **Not applicable**.

### 1.1 `PokToken` (`src/PokToken.sol`)

| Item | Result | Evidence |
|---|---|---|
| CEI / `nonReentrant` | Not applicable | No external calls; OpenZeppelin's `_mint` has no hooks. |
| Access control | Pass | No `Ownable`, no privileged functions, no `mint`/`burn`/pause (`:11`; [Token without owner](../DESIGN_DECISIONS.md#token-without-owner)). Test: `test/unit/PokToken.t.sol:149` (`test_NoPrivilegedSurface`). |
| Arithmetic | Pass | Running sum with 0.8 overflow checks (`:33`), exactly equal to `TOTAL_SUPPLY` (`:35`). Tests: `PokToken.t.sol:117-141`, `test/fuzz/PokToken.fuzz.t.sol:89-176`. |
| `permit` | Pass | Unmodified `ERC20Permit` from OpenZeppelin 5.7.0 (`:5,27`): per-holder nonce, `deadline` and EIP-712 domain with `chainid` (recomputed if it changes). Tests: replay `PokToken.t.sol:205`, expiry `:186` and fuzz `PokToken.fuzz.t.sol:248-347`. |
| Deployment: distribution | Pass in the contract; the rest is a limitation | Lengths (`:28`), zero address (`:31`), exact sum (`:35`). That each custodian receives what `docs/TOKENOMICS.md` states (30/25/20/15/10 M) and that the precomputed address matches is up to the script, which does not exist (section 7). |
| Centralization | Not applicable | No roles. |

### 1.2 `Presale` and its modules (`src/Presale.sol`, `src/presale/*.sol`, `src/libraries/*.sol`)

| Item | Result | Evidence |
|---|---|---|
| CEI in every function with external calls | Pass | `buyWithStable`: effects in `_processBuy` (`PresaleBuy.sol:65-67`) before `safeTransferFrom` (`:27`). `buyWithEther`: effects (`:36-37`) before the `call` (`:39`). `claim`: `claimed` and `totalClaimed` (`PresaleClaim.sol:50-51`) before `safeTransfer` (`:54`). `withdrawUnsold` and `emergencyERC20Withdraw` do not write their own state (`PresaleAdmin.sol:44-62`). Demonstrated: the hostile receiver sees `totalSold` already updated (`test/unit/ReentrancyEth.t.sol`, `test_receiverCannotReenterBuyWithEther`). |
| `nonReentrant` on buys, claim and withdrawals | Pass | `PresaleBuy.sol:20,33`, `PresaleClaim.sol:42`, `PresaleAdmin.sol:44,58`. A single guard (`ReentrancyGuard` in `PresaleClaim.sol:14`) shared by all of them. |
| `onlyOwner` on every admin function, and a test that rejects a third party | Pass | `PresaleAdmin.sol:19,24,29,34,39,44,58`. Test: `test/unit/PresaleAdmin.t.sol:319` (`test_onlyOwnerFunctionsRejectThirdParty`) covers all seven. |
| `Ownable2Step`; no `renounceOwnership` usable to lock funds | Accepted (R9) | `PresaleAdmin.sol:15` inherits `Ownable2Step`; `renounceOwnership` is not overridden. Demonstrated (PoC-T `renounceKeepsClaimsAndLocksUnsold`): after renouncing, `claim` delivers everything purchased and the unsold cap stays in the contract. |
| The owner cannot withdraw the amount owed | Pass | `withdrawUnsold` only withdraws `balance - (totalSold - totalClaimed)` (`PresaleAdmin.sol:47-51`) and only after `endingTime` (`:45`, `PresaleConfig.sol:115-117`); `emergencyERC20Withdraw` rejects the sale token (`PresaleAdmin.sol:59`). Tests: `test/unit/ClaimEdge.t.sol:62,100`, `test/fuzz/Presale.fuzz.t.sol:506`. |
| The owner cannot prevent claims indefinitely | Pass / Accepted (R6) | `setClaimStart` only once (`PresaleClaim.sol:80`) and capped at `endingTime + 30 days` (`:85-86`); without a call, automatic TGE (`:93-96`). Tests: `test/unit/Claim.t.sol:144,162`. |
| The pause stops purchases, not claims | Pass | `whenNotPaused` only on `buy*` (`PresaleBuy.sol:21,33`); `claim` does not have it (`PresaleClaim.sol:42`). Tests: `PresaleAdmin.t.sol:19`, `Claim.t.sol:304`. |
| Oracle: `price > 0`, age, `answeredInRound >= roundId` | Pass | `PresalePricing.sol:19,20,21`. Tests: `Presale.fuzz.t.sol:542,573,598`. |
| Explicit feed decimals | Accepted (R13) | Constant `FEED_TO_18 = 1e10` (`PresaleMath.sol:13,72-74`); the feed's `decimals()` is not read. |
| If the oracle reverts, stablecoins keep working | Pass | `_stableUsdValue` does not call the feed (`PresalePricing.sol:27-33`); neither does `claim`. |
| Multiply before dividing; rounding in favor of the protocol | Pass | `PresaleMath.sol:23` (tokens down), `:31` (cost up), `:66` (USD value of ETH down); `VestingMath.sol:23-24` (down). Tests: `test/fuzz/PresaleMath.fuzz.t.sol:15-146`. |
| 6- and 18-decimal stablecoins give the same result | Pass | `PresaleMath.sol:57-59` (exact); immutable decimals read at deployment (`PresaleConfig.sol:85-88,100-101`). Tests: `test/fuzz/PresaleFuzz.t.sol:98,119`, `test/unit/PresaleStorageEdge.t.sol:203`. |
| Purchase that crosses phases: exact sum, no extra tokens | Pass | `fillPhase` assigns at most `available` and charges `ceil` (`PresaleMath.sol:40-50`); section 3 (attack 1) reasons that `cost <= remaining` always holds. Tests: `PresaleMath.fuzz.t.sol:63-125`, `Presale.fuzz.t.sol:261-381`. |
| Vesting at `claimStart`, midway and at the end; never more than purchased | Pass | `VestingMath.sol:20-25`. Tests: `test/fuzz/VestingMath.fuzz.t.sol`; halmos proves the exact TGE and the end (section 5), not `vested ≤ total`. |
| No division by zero | Pass | Phase price `!= 0` (`PresalePhases.sol:55`); `VESTING_DURATION` constant `180 days` (`PresaleClaim.sol:21`); `BPS` and `PRICE_SCALE` are constants. |
| Type conversions without truncation | Pass | Phase fields checked against their maximum before the cast (`PresalePhases.sol:54-58,62`); `SafeCast` on `sold` (`:85`), `purchased` (`PresaleClaim.sol:75`) and `claimed` (`:50`). |
| `SafeERC20` on all transfers | Pass | `PresaleBuy.sol:27`, `PresaleClaim.sol:54`, `PresaleAdmin.sol:53,60`. |
| Fee-on-transfer tokens | Documented assumption (`docs/SECURITY.md`, section 5) | The full `amount_` is credited (`PresaleBuy.sol:24-27`). Demonstrated (PoC-T `feeOnTransferCreditsFullAmount`): with a 1% fee, 1,000 USD are credited and the receiver gets 990. See I-02. |
| No assumptions about the return value of `transfer`/`approve` | Pass | Everything goes through `SafeERC20`; `Presale` never calls `approve`. |
| `minTokensOut` on both purchase functions | Pass | `_processBuy` (`PresaleBuy.sol:63`), shared by `buyWithStable` (`:25`) and `buyWithEther` (`:37`). Tests: `test/fuzz/PresaleLimits.fuzz.t.sol:242`; PoC-T `frontRunCrossPhaseMinTokensOut`. |
| A third party cannot cheaply and repeatedly make someone else's purchase revert | Pass, with R12 | The only ways are to actually buy (filling the phase or the cap) or to be the owner (blacklist, pause: R4, R5). Donating POK only raises the balance. On Sepolia, buying is free (faucet): R12. |
| Bounded loops | Pass | `PRESALE_PHASES_COUNT = 3`: `PresalePhases.sol:51,83,98-103,116-131`, `PresaleViews.sol:27`. The `while` in `_previewAllocation` terminates: each iteration sets `remaining = 0` or adds 1 to `phaseIdx` (`:126-130`). |
| A funds receiver that reverts does not block claims | Pass | The receiver is only involved in `buyWithEther` (`PresaleBuy.sol:39-40`); `claim` sends to `msg.sender` itself (`PresaleClaim.sol:54`). Test: `test/unit/Presale.t.sol:281`. ETH purchases do get blocked (assumption in `docs/SECURITY.md`, section 5). |
| No function depends on a third party acting | Pass | `claim` does not need the owner (automatic TGE, `PresaleClaim.sol:93-96`). |
| `permit` | Not applicable | `Presale` does not use `permit`. |
| Deployment: the presale does not sell without the full balance | Pass | `PresaleBuy.sol:50-51`. Test: `Presale.fuzz.t.sol:482`. |
| Deployment: precomputed address, Etherscan | Limitation | `script/` empty (deployment was a later phase). PoC-T `nonceShiftLeavesPresaleUnfunded` (see attack 8). |
| Documented centralization | Accepted | R1, R2, R4, R5, R6, R9 and R10 (`docs/SECURITY.md`, section 7). |

### 1.3 `TeamVesting` (`src/TeamVesting.sol`) and the treasury and reserve `VestingWallet` contracts

| Item | Result | Evidence |
|---|---|---|
| CEI / reentrancy | Pass (OpenZeppelin) | `VestingWallet.release(token)` adds to `_erc20Released` before `safeTransfer`; the ETH `release()` does the same before `sendValue`. The destination is always `owner()`. |
| Access control | Accepted (R8) | `release` is public but pays the owner; single-step `transferOwnership` and `renounceOwnership` are inherited (`TeamVesting.sol:14-19`). |
| Arithmetic | Pass | Cliff 365 days ≤ duration 1,095 days (`:22,25`); `VestingWalletCliff` reverts if the cliff exceeds the duration. Tests: `test/unit/TeamVesting.t.sol`, `TeamVestingEdge.t.sol`, `test/fuzz/TeamVesting.fuzz.t.sol`, `TreasuryVesting.t.sol`, `CommunityReserve.t.sol`. |
| Immutable schedule | Pass | `start`, `duration` and `cliff` are immutable in OpenZeppelin; no functions change them. |
| Alignment with the TGE | Accepted (R10) / limitation | Nothing on-chain; it depends on the script. |

### 1.4 Secrets, configuration and dApp

| Item | Result | Evidence |
|---|---|---|
| No keys or `.env` in the history | Pass | In the private development repository, `git log --all --name-only` only shows `.env.example`, with its three variables empty; `.gitignore` excludes `.env*`, `*.pem`, `*.key`. |
| Pinned dependencies | Pass | Submodules at a fixed commit: `lib/openzeppelin-contracts` `cab1993` (5.7.0), `lib/forge-std` `429be6e` (v1.18.0). |
| dApp (approvals, `chainId`, CSP, etc.) | Not applicable | The dApp did not exist in this commit. |

---

## 2. Review areas

| Area | Result | Detail |
|---|---|---|
| Reentrancy and CEI order in `buy*`, `claim` and `withdrawUnsold` | Mitigated | CEI and `nonReentrant` (section 1.2). **Demonstrated:** reentering from the ETH receiver into `buyWithEther`, `buyWithStable` or `claim` reverts with `ReentrancyGuardReentrantCall` and the outer purchase continues (`test/unit/ReentrancyEth.t.sol`, 3 new tests); reentering from the sale token into `claim` reverts (`test/unit/ClaimEdge.t.sol:34`). Reads during the callback: the state is already written, so the views do not return intermediate data. |
| Oracle: price ≤ 0, stale, incomplete round, decimals | Mitigated; decimals accepted (R13) | `PresalePricing.sol:19-21`; tests in `test/fuzz/Presale.fuzz.t.sol:542-620`. With `updatedAt` in the future or a price that overflows when scaled, it reverts with `Panic` instead of a custom error (`Presale.fuzz.t.sol:613,620`; I-04). No sequencer check: not applicable (Sepolia is an L1). |
| Arithmetic: rounding, 6/18 decimals, division by zero | Mitigated | Section 1.2. No path gives the buyer extra tokens (reasoned in attack 1 and covered by fuzzing). |
| Access control: each `onlyOwner` and its worst case | Mitigated / accepted | The worst cases are in `docs/SECURITY.md`, section 6, and were checked against the code: none touches the amount owed or blocks `claim`. The only way to delay it: R6 (30 days at most). |
| Non-standard tokens: USDT without a return value, fee on transfer | Mitigated / assumption | No return value: `SafeERC20`. Fee: the amount received is not measured (I-02). Decimals that change after deployment: no effect (`PresaleStorageEdge.t.sol:203`). |
| Front-running: phase crossing and `minTokensOut` | Mitigated | **Demonstrated** (PoC-T `frontRunCrossPhaseMinTokensOut`): the victim quotes 1,000 USD = 100,000 POK in phase 1; the attacker buys 99,500 USD and leaves 50,000 POK in the phase; with `minTokensOut = 100,000 POK` the victim's purchase reverts with `InsufficientTokensOut(83,333.33…, 100,000)`; without protection it receives 50,000 + 33,333.33… POK at the blended price, which is correct. |
| Denial of service: reverting receiver, loops | Mitigated / assumption | Loops bounded at 3; the receiver only blocks ETH purchases (documented assumption). ETH forced in with `selfdestruct` blocks nothing (PoC-T `forcedEthIsStuck`; I-03). |
| `permit`: replay and expiry | Mitigated | Unmodified OpenZeppelin; tests `PokToken.t.sol:186,205` and fuzz `PokToken.fuzz.t.sol:248-347`. "Permit front-running" (someone uses the signature first) only affects contracts that do `permit` + `transferFrom` without a `try`; none in `src/` does. To be reviewed once the dApp exists. |

---

## 3. The 9 targeted attacks

| # | Attack | Result |
|---|---|---|
| 1 | Buy more than the total cap or a phase cap using phase crossing and rounding | **Mitigated by** `fillPhase` (`src/libraries/PresaleMath.sol:40-50`), `SafeCast.toUint96` on `sold` (`src/presale/PresalePhases.sol:85`) and the defensive check on `maxSellingAmount` (`:139-143`). If `wanted > available`, then `remaining·1e6 ≥ (available+1)·price`, and since `remaining` is an integer, `remaining ≥ ⌈available·price/1e6⌉ = cost`: the cost charged never exceeds what is left, the phase delivers exactly `available` and the rest moves on to the next phase, rounded down. Splitting a purchase into several does not give more: `⌊x⌋+⌊y⌋ ≤ ⌊x+y⌋`, and whoever fills a phase pays the same `ceil`. Tests: `test/fuzz/PresaleMath.fuzz.t.sol:63,80,108`, `test/fuzz/Presale.fuzz.t.sol:261,300,332,359`, `test/fuzz/PresaleFuzz.t.sol:208,287`, invariant I2. |
| 2 | Exceed the per-wallet maximum by splitting purchases or crossing phases | **Mitigated by** `_checkWalletLimits` (`src/presale/PresaleLimits.sol:29-33`), which compares in USD the accumulated amount plus the full value of the purchase, before the allocation across phases (`src/presale/PresaleBuy.sol:57`), and records the full value, dust included (`:67`). The limit does not depend on the phase or on the number of purchases. Tests: `test/fuzz/PresaleLimits.fuzz.t.sol:210`, `test/unit/PresaleLimitsEdge.t.sol`. It can be bypassed with many wallets: accepted risk R12. |
| 3 | Claim more than purchased by combining claims at different times | **Mitigated by** `claimable = vested(purchased, t) - claimed` (`src/presale/PresaleClaim.sol:100-104`) with `vested ≤ total` and monotonic in time and total (`src/libraries/VestingMath.sol:20-25`). There are no purchases after the first possible claim: the last phase expires with `block.timestamp >= endTime` and `endTime ≤ endingTime ≤ claimStart` (`PresalePhases.sol:64,100`; `PresaleClaim.sol:82`), checked in `test/unit/ClaimEdge.t.sol:133`. Even if there were, monotonicity in the total prevents the underflow. Tests: `test/fuzz/PresaleFuzz.t.sol:348`, `test/fuzz/VestingMath.fuzz.t.sol`, invariants I4 and `claimedNeverExceedsVestedIdeal`. halmos proves the value at the TGE and at the end; `vested ≤ total` and monotonicity timed out in the solver (section 5), so they rest on fuzzing and on the reasoning. |
| 4 | Leave the presale without funds to pay claims (owner withdrawals) | **Mitigated by** `withdrawUnsold` (`src/presale/PresaleAdmin.sol:47-51`: only the excess over `totalSold - totalClaimed`, after `endingTime`) and `emergencyERC20Withdraw` (`:59`: rejects the sale token). During the sale no POK leaves the contract, and `PokToken` has no fee, `burn` or rebase. Tests: `test/unit/ClaimEdge.t.sol:62,100`, `test/fuzz/Presale.fuzz.t.sol:506`, invariants I3 and `ownerNeverTakesOwed`. |
| 5 | Block everyone's claims (malicious owner or reverting receiver) | **Mitigated by** `claim` without `whenNotPaused` or blacklist (`src/presale/PresaleClaim.sol:42-55`), a capped and automatic TGE (`:79-96`) and sending to the caller itself (`:54`). The funds receiver takes no part in `claim`. `renounceOwnership` does not affect it (PoC-T `renounceKeepsClaimsAndLocksUnsold`). The owner can only delay the TGE until `endingTime + 30 days`: accepted risk R6. Tests: `test/unit/Claim.t.sol:304`, `test/unit/PresaleAdmin.t.sol:19,266`. |
| 6 | Manipulate the ETH price with a stale oracle | **Mitigated by** `getEtherPrice` (`src/presale/PresalePricing.sol:19-21`): price > 0, `updatedAt != 0`, age ≤ 2 h and `answeredInRound >= roundId`. Tests: `test/fuzz/Presale.fuzz.t.sol:542,573,598`, `test/unit/Presale.t.sol` (oracle section), `test/fork/PresaleFork.t.sol`. A deviated price within the 2 h is accepted: accepted risk R13. Future `updatedAt`: `Panic` (I-04). |
| 7 | Buy before the start, after the end or while the sale is paused | **Mitigated by** `_checkBuyer` (`src/presale/PresaleBuy.sol:48-49`) and `whenNotPaused` (`:21,33`); in addition, every expired phase is skipped (`src/presale/PresalePhases.sol:100`). Tests: `test/fuzz/Presale.fuzz.t.sol:383,447`, `test/unit/PresaleAdmin.t.sol:19,245`. |
| 8 | Break the distribution at deployment (wrong precomputed address, altered nonce) | **Partially mitigated** by `PokToken` (`src/PokToken.sol:28-35`: lengths, zero address, exact sum) and by `_checkBuyer` (`src/presale/PresaleBuy.sol:50-51`), which makes the sale fail closed if the presale did not receive its share. **Demonstrated** (PoC-T `nonceShiftLeavesPresaleUnfunded`): if the expected nonce is spent between the deployment of the token and that of the presale, the 30,000,000 POK end up at an address with no code (lost) and every purchase reverts with `PresaleNotFunded(0, MAX)`: no buyer loses money, but the distribution is broken. This is accepted risk R11; the check belongs to the script, which **does not exist** in this commit (limitation). The contract does not check that each custodian receives what `docs/TOKENOMICS.md` states. |
| 9 | Reenter from the ETH receiver or from a malicious token | **Mitigated by** `nonReentrant` on the five functions with external calls (section 1.2) and CEI. **Demonstrated:** hostile ETH receiver (`test/unit/ReentrancyEth.t.sol`, new) and sale token with a hook (`test/unit/ClaimEdge.t.sol:34`). The stablecoins and the sale token are immutable and chosen by the deployer. |

---

## 4. Attempts to break each invariant (`test/invariant/`)

Invariants I1 to I7 are in `InvariantsBase.t.sol` and run in two suites (`InvariantsTest`, with the real limits, and `InvariantsSoldOutTest`, without a per-wallet limit). `PresaleAdmin.invariant.t.sol` has six more, with a mock sale token that allows donations. The sequences were reasoned about on the code; those marked "PoC" were executed.

| Invariant | Sequence used to try to break it | Result |
|---|---|---|
| I1 `sum(purchased) == totalSold` (`InvariantsBase.t.sol:79`) | Purchase that crosses two phases with dust; purchase that reverts with `SoldOut` halfway through the allocation; ETH purchase with rounding. | Holds: `totalSold += q.tokens` and `purchased += q.tokens` use the same value (`PresalePhases.sol:87`, `PresaleBuy.sol:66`); a revert undoes everything. |
| I2 `sold ≤ cap`, `totalSold ≤ max` (`:92`) | Fill the phase exactly to its cap and buy 1 wei of USD more; let phase 1 expire with free cap and buy in phase 2; quote and buy with the exact remaining cap + 1. | Holds: `fillPhase` does not go beyond `available`, plus `SafeCast` and the defensive check (`PresalePhases.sol:139`). The excess reverts with `SoldOut` (`Presale.fuzz.t.sol:359`). |
| I3 balance ≥ amount owed (`:104`) | `withdrawUnsold` right after `endingTime` and then all the claims; repeated `withdrawUnsold`; `emergencyERC20Withdraw(POK)`. | Holds: the withdrawal leaves exactly the amount owed and each claim lowers balance and debt equally. It would only break with a sale token with a fee or rebase (not the case of `PokToken`). |
| I4 `claimed ≤ purchased`, balances (`:109`) | Claim at the TGE, later purchase and claim again; claims at many instants; reentrancy in `claim`. | Holds: there are no purchases after the TGE (`ClaimEdge.t.sol:133`), `vested` is monotonic (fuzz `VestingMath.fuzz.t.sol:91`; halmos did not finish, section 5) and the reentrant call reverts. |
| I5 the phase never decreases (`:123`) | Purchase in phase 2 after phase 1 expires, and then a small purchase. | Holds: `currentPhase` is only written with `finalPhase`, which starts at `currentPhase` and only grows (`PresalePhases.sol:89-91,113,130`). |
| I6 constant supply (`:128`) | Look for any path to `_mint`/`_burn`. | Holds: only the constructor mints (`PokToken.sol:32`). |
| I7 the presale holds no ETH or stablecoins (`:133`) | (a) Send ETH with `selfdestruct`; (b) direct `usdt.transfer(presale, x)`. | **Breaks outside the handler** (PoC-T `forcedEthIsStuck` for (a); (b) is an ordinary ERC-20 transfer). No impact on the accounting or on purchases: the ETH is stuck (there is no withdrawal function) and the owner recovers the stablecoins with `emergencyERC20Withdraw`. The invariant is only true for the contract's own flows. See I-03. |
| `invariant_balanceCoversOwed` (`PresaleAdmin.invariant.t.sol:48`) | Same as I3, with POK donations. | Holds: donating only increases the balance; the owner can withdraw what was donated after the end (intended behavior). |
| `invariant_conservation` (`:54`) | Same as I1 and I4. | Holds. |
| `invariant_claimedNeverExceedsVestedIdeal` (`:73`) | Claims 1 s after the TGE and midway through vesting with totals that are not multiples of 5. | Holds: `VestingMath` rounds down and stays within less than 2 wei of the ideal (`VestingMath.fuzz.t.sol:66`). |
| I8 `invariant_tgeFrozenAfterFirstClaim` (`:89`) | Claim exactly at `endingTime + 30 days` (automatic TGE) and, in the same second, `setClaimStart`. | Holds, with an edge case: **demonstrated** (PoC-T `setClaimStartAfterClaimOnlySameValue`) that `setClaimStart` can succeed after a claim, but only with the same value (`endingTime + 30 days`); `+1` reverts with `ClaimStartTooLate`. The effective TGE does not change. |
| `invariant_ownerNeverTakesOwed` (`:95`) | `emergencyERC20Withdraw(saleToken)`; `withdrawUnsold` before the end. | Holds: both revert. |
| `invariant_presaleHoldsNoStables` (`:109`) | Same as I7. | Same as I7: true for the contract's own flows. |

### Gaps in the invariants and in the handler

None of them allows a property of the contract to be broken; they are paths that the invariant suite does not exercise (unit or fuzz tests cover them in part). They are collected in I-06.

1. **A per-wallet limit invariant is missing:** `usdContributed[a] ≤ maxPerWalletUsd` and `usdContributed[a] == sum of the usdValue of its purchases` are not in `test/invariant/` (they are in `test/fuzz/PresaleLimits.fuzz.t.sol:210`). `PresaleViews.sol:50-51` depends on it to avoid underflow.
2. **`minTokensOut` always 0** in the handler's three purchases (`handlers/PresaleHandler.sol:104,123,139`): the `InsufficientTokensOut` branch is never exercised in invariants.
3. **Fixed oracle:** the handler does not change price, age or rounds; ETH purchases never revert because of the feed within a sequence.
4. **No owner change:** `transferOwnership`/`acceptOwnership`/`renounceOwnership` are not in the handler; nor are buyers outside `actorList` (I1 only sums the handler's actors).
5. **Donations excluded with the real token** (`InvariantsBase.t.sol:59-62`): with `PokToken`, excess balance is only tested in the mock suite.
6. **I7 and `presaleHoldsNoStables`** only hold under the handler (see table).
7. **No invariants for `TeamVesting` or the `VestingWallet` contracts** (unit and fuzz tests only).

---

## 5. halmos on the vesting formula

| Item | Value |
|---|---|
| Version | halmos **0.3.3** (`.venv-audit/bin/pip install halmos`, virtual environment outside git) |
| Test | `test/fuzz/VestingMath.halmos.t.sol`, contract `VestingMathHalmosTest`. `forge test` does not run the `check_*` functions (their names do not start with `test`), so they do not change the normal suite or the coverage. |
| Command | `.venv-audit/bin/halmos --contract VestingMathHalmosTest --solver-timeout-assertion 120000` (solver `yices`, the default) |
| Parameters | The real ones from `PresaleClaim`: `TGE_BPS = 2_000`, `VESTING_DURATION = 180 days`; `total ≤ 30,000,000 POK` (sale cap, `docs/TOKENOMICS.md`), times ≤ 3,650 days. |

| Property | Function | Result |
|---|---|---|
| From `elapsed >= 180 days` the exact total is vested | `check_fullAtOrAfterEnd` | **PASS**, trivial: it only goes through the `elapsed >= duration` branch, which returns `total` |
| Exactly at the TGE, `⌊total · 2,000 / 10,000⌋` is vested | `check_atTgeIsRoundedDownShare` | **PASS**, trivial: it fixes `elapsed = 0` |
| `vested ≤ total` | `check_neverExceedsTotal` (removed) | **TIMEOUT** at 120 s, 7 paths |
| Monotonic in time and total at once (`t1 ≤ t2`, `e1 ≤ e2`) | `check_monotonicInTimeAndTotal` (removed) | **TIMEOUT** at 120 s, 13 paths |

Final result of the file kept in the repository: `Symbolic test result: 2 passed; 0 failed` (1 and 3 paths, 0.01 s). **The two proven properties are checks of the endpoints, not a verification of the formula:** neither goes through the linear segment `(total - atTge) * elapsed / duration`, which is the part with rounding risk. A first attempt with no time limit (`--solver-timeout-assertion 0`) had been running for more than 5 minutes per query on the two nonlinear properties and was stopped.

The two properties that do not finish contain `(total - atTge) * elapsed / duration`, a product of two 256-bit symbolic values, which bit-vector solvers handle poorly. They were removed from the file so as not to leave a failing test; **they remain without formal proof** and are only covered by the fuzz tests (`test/fuzz/VestingMath.fuzz.t.sol:12` and `:91`, 1,000 runs each) and by the reasoning in section 3 (attack 3). No other solver (`z3`, `bitwuzla`) was tried, nor was the property reformulated to make it linear. Since the removed functions are not in the repository, the two TIMEOUTs cannot be reproduced from it.

---

## 6. Findings

### Summary

| Severity | Count | Identifiers |
|---|---|---|
| Critical | 0 | — |
| High | 0 | — |
| Medium | 0 | — |
| Low | 1 | B-01 |
| Informational | 6 | I-01 to I-06 |

Since there are no critical, high or medium findings, no mandatory fix is required. For B-01, a reasoned acceptance is proposed; for the informational ones, the suggested action is given in each. **The absence of findings of medium severity or above does not mean that the code is secure** (section 7).

The statuses below are those at the time of this review. The later decision on each finding is in `docs/AUDIT.md`, section 6.

### [B-01] Stablecoins are always valued at 1 USD, ignoring a loss of peg
- **Severity:** Low · **Status:** Open (acceptance proposed)
- **Severity rationale:** impact limited to the project's funds (not the buyers') and low likelihood (it requires an external depeg of the chosen stablecoin); no privileged actor.
- **Location:** `src/presale/PresalePricing.sol`, function `_stableUsdValue` (lines 27-33); `src/libraries/PresaleMath.sol`, `stableToUsd18` (lines 57-59).
- **Description:** the USD value of a USDT or USDC payment is its amount scaled to 18 decimals, without an oracle. `docs/SECURITY.md` documents the assumption that they charge no fee (section 5), but not the 1:1 peg assumption, and it is not listed among the accepted risks.
- **Scenario:** 1) the accepted stablecoin trades at 0.90 USD on the market; 2) a buyer acquires 5,000 units for 4,500 real USD; 3) `buyWithStable` credits 5,000 USD (`PresalePricing.sol:32`) and assigns the corresponding POK; 4) the receiver gets an asset worth 10% less than what was credited.
- **Impact:** the project sells POK below the phase price for as long as the depeg lasts; the per-wallet limit is also measured in nominal USD. On Sepolia the stablecoins are valueless `MockERC20` tokens: the real impact in this environment is nil, but the severity is assigned for the code, not for the environment.
- **Recommendation:** accept it and add it to the accepted risks table in `docs/SECURITY.md` (section 7) when writing the final report, with the reason (testnet, test stablecoins, no stablecoin oracle for simplicity). The code alternative (a USDC/USD and USDT/USD oracle with its own staleness limit) adds two external dependencies and brings no value to the demo.
- **Resolution:** decision pending. Proposal: **reasoned acceptance** (new risk "R15 — 1:1 stablecoin peg").

### [I-01] Exactly at `endingTime`, and between the end of the last phase and `endingTime`, a purchase reverts with `SoldOut`, not with `SaleEnded`
- **Severity:** Informational · **Status:** Open
- **Rationale:** no loss scenario; it only affects the error message and the quote shown by the dApp.
- **Location:** `src/presale/PresaleBuy.sol:49` (`block.timestamp > endingTime`) versus `src/presale/PresalePhases.sol:100` (`block.timestamp >= endTime`) and `:64` (`endTime ≤ endingTime`); `src/presale/PresaleViews.sol:68`.
- **Description:** the effective purchase window ends at the `endTime` of the last phase, which is never later than `endingTime`. Exactly at `endingTime`, or in the gap if the last phase ends earlier, `_checkBuyer` lets the purchase through and `_previewAllocation` returns `SoldOut` even if there is unsold cap; `quoteStable`/`quoteEther` show `SoldOut`, not `Ended`. The test `test/unit/ClaimEdge.t.sol:133` already describes it, and also points out that the "accepted edge case" recorded in an internal design document (purchase and claim in the same second) is unreachable.
- **Recommendation:** document it in the final report and in the dApp (treat `SoldOut` with free cap as "sale ended"); correct that mention in the internal design document. There is no need to change `src/`.
- **Resolution:** —

### [I-02] With a fee-on-transfer token, the full amount is credited
- **Severity:** Informational · **Status:** Open
- **Rationale:** the payment tokens are immutable and chosen by the deployer; there is no path for an attacker to introduce a token with a fee. Assumption already documented in `docs/SECURITY.md`, section 5.
- **Location:** `src/presale/PresaleBuy.sol:24-27`.
- **Description:** `amount_` is credited, not what reaches the receiver. Demonstrated (PoC-T `feeOnTransferCreditsFullAmount`): token with a 1% fee, purchase of 1,000 units → `usdContributed = 1,000 USD`, 100,000 POK, the receiver gets 990.
- **Recommendation:** the deployment script should only deploy `MockERC20` without a fee (already planned) and the final report should cite it as an assumption. Measuring the balance received (a `balanceOf` of the receiver before and after the transfer) is possible, but it adds two external calls and gas to every purchase for a case the deployment already rules out; it is not worth it.
- **Resolution:** —

### [I-03] I7 and `presaleHoldsNoStables` break outside the handler; forced ETH gets stuck
- **Severity:** Informational · **Status:** Open
- **Rationale:** no impact on the accounting, purchases or claims; only the sender loses their ETH.
- **Location:** `test/invariant/InvariantsBase.t.sol:133-137`, `test/invariant/PresaleAdmin.invariant.t.sol:109-112`; `Presale` has no `receive` and no ETH withdrawal (`src/presale/PresaleAdmin.sol`).
- **Description:** ETH sent with `selfdestruct` (or as the recipient of block rewards) and stablecoins sent with a direct `transfer` increase the presale's balance. Demonstrated for ETH (PoC-T `forcedEthIsStuck`): the balance stays at 1 ETH after the purchase and nothing moves it; purchases keep working.
- **Recommendation:** reword the comment of the two invariants ("the presale's flows leave no funds behind") so that they are not read as a global property; in the final report, state that forced ETH is not recoverable.
- **Resolution:** —

### [I-04] Some reverts are `Panic` instead of a custom error
- **Severity:** Informational · **Status:** Open
- **Rationale:** all of them revert anyway; only the diagnosis changes.
- **Location:** `src/presale/PresalePricing.sol:20` (`block.timestamp - updatedAt` with a future `updatedAt`: `Panic(0x11)`), `:22` and `src/libraries/PresaleMath.sol:73` (price that overflows when scaled: `Panic(0x11)`), `src/presale/PresalePhases.sol:75-77` (`phases(i)` with `i ≥ 3`: `Panic(0x32)`, while `getPhase` uses `InvalidPhase`).
- **Description:** behavior already pinned by tests (`test/fuzz/Presale.fuzz.t.sol:613,620`) and checked again (PoC-T `oracleFutureUpdatedAtPanics`, also through `buyWithEther`). The project's rule is to use custom errors.
- **Recommendation:** optional: `updatedAt > block.timestamp` → `StaleOraclePrice`; `phases` with the same check as `getPhase`. It does not justify reopening `src/` on its own.
- **Resolution:** —

### [I-05] The `Presale` constructor does not reject repeated addresses
- **Severity:** Informational · **Status:** Open
- **Rationale:** only a configuration mistake in the deployment itself causes it; the parameters are immutable and public, and can be verified before using the contract.
- **Location:** `src/presale/PresaleConfig.sol:75-78`.
- **Description:** only the zero address is rejected. Demonstrated (PoC-T `constructorAcceptsRepeatedAddresses`): it deploys with `saleToken == usdt == usdc`. `fundsReceiver == presale` (with the precomputed address) is not rejected either: ETH purchases would revert and the stablecoins would stay in the presale (recoverable by the owner with `emergencyERC20Withdraw`).
- **Recommendation:** the deployment script should check, before deploying, that the five addresses are different and that the receiver is not the presale; document it in the script's test.
- **Resolution:** —

### [I-06] Gaps in the invariant suite
- **Severity:** Informational · **Status:** Open
- **Rationale:** test quality; there is no exploit scenario.
- **Location:** `test/invariant/` (details in section 4, "Gaps").
- **Description:** the per-wallet limit invariant is missing; the handler does not use `minTokensOut`, does not vary the oracle, does not change the owner and does not include external buyers; there are no invariants for the vesting contracts.
- **Recommendation:** optional testing task: add `usdContributed ≤ maxPerWalletUsd` and `usdContributed == Σ usdValue` to `InvariantsBase`, a random `minTokensOut` in one of every N purchases, and an action that moves the feed (price, age, round).
- **Resolution:** —

### Already accepted risks touched during the review (not new findings)

| Risk | Where it came up |
|---|---|
| R4 blacklist, R5 pause | Attacks 5 and 7; front-running by the owner. |
| R6 `setClaimStart` | Attack 5; I8. |
| R9 `renounceOwnership` in `Presale` | PoC-T `renounceKeepsClaimsAndLocksUnsold`. |
| R10 TGE aligned by the script, R11 nonce | Attack 8; PoC-T `nonceShiftLeavesPresaleUnfunded`. |
| R12 limit that can be bypassed with many wallets | Attack 2; cheap front-running on Sepolia. |
| R13 trust in the oracle | Attack 6. |
| R8 ownership of the vesting wallets | Section 1.3. |
| A reverting receiver blocks ETH purchases (`docs/SECURITY.md`, section 5) | Section 1.2, DoS. |

---

## 7. Limitations

- **No deployment script** (`script/` was empty in this commit). The following could not be verified: the precomputed token address, the nonce order, that each custodian receives what `docs/TOKENOMICS.md` states, `setClaimStart(T)` before any `transferOwnership`, `presale.claimStart() == team.start()`, or the Etherscan verification. Attack 8 was demonstrated only with a simulated deployment in a test.
- **No dApp** (it did not exist yet): nothing on the dApp checklist was reviewed (approvals, `chainId`, CSP, `simulateContract`, `npm audit`), nor the use of `permit` from the interface.
- **`VestingWallet` and `VestingWalletCliff`** from OpenZeppelin 5.7.0 were reviewed only in what the custodians use; the library is trusted, as are `ERC20`, `ERC20Permit`, `SafeERC20`, `Ownable2Step`, `Pausable`, `ReentrancyGuard` and `SafeCast`.
- **Real oracle:** there is only one fork test (`test/fork/PresaleFork.t.sol`), which needs `SEPOLIA_RPC_URL`; it was not run during this review. The real heartbeat of the Sepolia ETH/USD feed was not checked against `MAX_ORACLE_STALENESS = 2 hours`: if the testnet feed lags longer, ETH purchases will revert (availability, not loss).
- **Aderyn** was not run (retired; `docs/audit/README.md`, section 3). Its usual detectors were covered in this review: centralization (section 1 and risks R1-R13), position of `nonReentrant` (first modifier on `buy*`; after `onlyOwner` on the withdrawals, with no practical effect), ETH sent to an arbitrary address (only to the immutable receiver), `ecrecover` (only inside OpenZeppelin's `ECDSA`), `push0` (EVM `cancun`, supported by Sepolia), `unchecked`/`assembly`/`delegatecall`/`tx.origin`/`selfdestruct` (none in `src/`, checked with `grep`).
- **halmos** only covers `VestingMath.vested` with the real parameters and bounds (`total ≤ 30M POK`, times ≤ 3,650 days); it does not cover `PresaleMath`, the allocation across phases or the contract state. Of the four properties attempted, two were proven (the endpoint ones, trivial) and two (`vested ≤ total` and monotonicity) timed out in the solver: there is no formal proof for them, only fuzzing.
- **Stablecoin peg, fees, real MEV:** these were reasoned about; no market behavior was measured.
- **Invariants:** the sequences in section 4 were reasoned about; only those marked as PoC were executed. Invariant fuzzing uses the repository's configuration (`runs = 256`, `depth = 50`); it was not increased.
- **Reviewer's scope:** self-audit of code produced by the same workflow; it does not replace an independent review.
