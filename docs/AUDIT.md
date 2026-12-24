# POK self-audit report

> **Disclaimer.** This is a **self-audit**, **not a third-party audit**. It was carried out by the same workflow that wrote the code. The project is deployed **only on the Sepolia testnet**, with no real money. This report documents what was checked, how, and with what result. **It does not certify that the code is secure**, nor does it replace an independent review.

> **Which code was reviewed.** The audited version is commit `12f9f8bfde87f0ba0f76aa911c370869ef9f4f2b` of the private development repository (2026-12-21). This public repository is an English translation of the later state of that code: comments, documentation and text strings were translated. Between the audited commit and the translated version, `src/` had two changes, **neither covered by this audit**:
>
> 1. **2026-12-21:** the test stablecoin was added (`src/test-tokens/TestStable.sol` and `src/interfaces/ITestStable.sol`, [Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins)). No audited file was modified.
> 2. **2026-12-23:** buyer vesting went from 180 to 90 days (`PresaleClaim.VESTING_DURATION`, [Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)). It is the only functional change to the audited contracts: one constant in `src/presale/PresaleClaim.sol`, plus comments in that file and in `src/interfaces/IPresaleClaim.sol`.
>
> The body of this report describes the code as reviewed, with 180 days, and has not been rewritten for the later changes. See "Changes after the audit" at the end.

- **Audited commit:** `12f9f8bfde87f0ba0f76aa911c370869ef9f4f2b` of the private development repository (2026-12-21). Its `src/` is identical to that of `00314b224702bfe46e328a727688d8f88bee3a0c`, the last commit before it that changed `src/`.
- **Dates:** 2026-12-20 to 2026-12-21.
- **Working documents:** [`docs/SECURITY.md`](SECURITY.md) (threat model), [`docs/audit/README.md`](audit/README.md) (static analysis), [`docs/audit/findings-triage.md`](audit/findings-triage.md) (Slither triage), [`docs/audit/manual-review.md`](audit/manual-review.md) (manual review). This report consolidates them and does not repeat their detail.
- **`file:line` references:** they were checked against the current `src/`. None has moved since the audit, because the later changes did not alter the number of lines of the audited files.

---

## 1. Executive summary

**Scope:** the 17 files in `src/` at the audited commit (1,388 lines): the `PokToken` token, the modular presale (`Presale` and its modules, libraries and interfaces) and `TeamVesting`. The OpenZeppelin 5.7.0 `VestingWallet` contracts that hold supply are also reviewed, as far as they are used. Details in section 3.

**Conclusion:** there are no remaining Critical, High or Medium findings. There is one Low finding (B-01), **Accepted** by the project owner as risk R15 in `docs/SECURITY.md`. There are also six Informational findings, all **Accepted**: none requires changing `src/`, and their recommended actions, which do not condition the closing of the audit, apply to the documentation, the deployment script or the tests. No finding remains open. The 24 historical findings of the original prototype (section 7) are **Fixed** in the audited code: 4 Critical, 10 Medium and 10 quality findings. Slither 0.11.6 reports 22 results on the audited commit: none is a finding, 12 are false positives and 10 are informational. `slither . --fail-high` exits with 0.

### Findings of this audit

| Severity | Total | Fixed | Accepted | Open |
|---|---|---|---|---|
| Critical | 0 | 0 | 0 | 0 |
| High | 0 | 0 | 0 | 0 |
| Medium | 0 | 0 | 0 | 0 |
| Low | 1 | 0 | 1 (B-01, risk R15) | 0 |
| Informational | 6 | 0 | 6 (I-01 to I-06) | 0 |

This table covers only the audited commit. A later security review of the deployment script, outside the scope of this report, left one Low finding open; see "Changes after the audit".

### Historical findings of the prototype (section 7)

| Severity | Total | Fixed |
|---|---|---|
| Critical (C1-C4) | 4 | 4 |
| Medium (M1-M10) | 10 | 10 |
| Quality (Q1-Q10) | 10 | 10 |

### Accepted risks
There are 15 accepted risks, R1 to R15 in `docs/SECURITY.md` (section 7). The centralization risks (blacklist, pause, `setClaimStart`, unlocked liquidity, EOA owner and community reserve window) are summarized in section 8.

---

## 2. Disclaimer

- **Self-audit.** It was carried out within the same development workflow that produced the code, without independent reviewers. It shares the possible blind spots of whoever wrote the code.
- **Testnet environment.** POK is deployed only on Sepolia. USDT and USDC are test tokens with a public faucet (`MockERC20` in the plan in force at the audited commit), and there is no real money. Severities are assigned based on the code (impact × likelihood) and are **not lowered because of the environment**. Where the environment changes the real impact, it is stated separately.
- **It does not replace a third-party audit** (accepted risk R14). An independent audit would be needed before using this code with real value.
- The absence of findings of Medium severity or higher **does not mean that the code is secure**. What could not be verified is in section 10.

---

## 3. Scope and commit

### Commit

All the commits in this table belong to the private development repository.

| Item | Value |
|---|---|
| Audited commit | `12f9f8bfde87f0ba0f76aa911c370869ef9f4f2b` (2026-12-21) |
| Last commit that changed `src/` before the audit | `00314b224702bfe46e328a727688d8f88bee3a0c` (2026-12-20) |
| Commit used for the static analysis | `508001670d6a2741c3ebf2616b4b6b1583b5c67b` (`docs/audit/README.md`) |
| Commit used for the manual review | `bd9ea290b71195042f7ac012a23476a969f8476f` (`docs/audit/manual-review.md`) |

`git diff --stat` over `src/`, from `00314b2` and from `5080016` to the audited commit, showed no differences. The conclusions of the threat model, the static analysis and the manual review therefore hold for the audited commit. Even so, Slither was **re-run on the audited commit** (section 9) and gave the same 22 results from the same 6 detectors. The commits between `00314b2` and the audited one only add documentation, Slither configuration in CI, tests (`test/unit/ReentrancyEth.t.sol`, `test/mocks/ReentrantEthReceiver.sol`, `test/fuzz/VestingMath.halmos.t.sol`) and three lines of `.gas-snapshot`.

### Files included (`wc -l`, audited commit)

| File | Lines |
|---|---|
| `src/PokToken.sol` | 37 |
| `src/Presale.sol` | 58 |
| `src/TeamVesting.sol` | 33 |
| `src/interfaces/IAggregator.sol` | 17 |
| `src/interfaces/IPresale.sol` | 275 |
| `src/interfaces/IPresaleClaim.sol` | 57 |
| `src/interfaces/IPresaleErrors.sol` | 156 |
| `src/libraries/PresaleMath.sol` | 75 |
| `src/libraries/VestingMath.sol` | 26 |
| `src/presale/PresaleAdmin.sol` | 63 |
| `src/presale/PresaleBuy.sol` | 69 |
| `src/presale/PresaleClaim.sol` | 105 |
| `src/presale/PresaleConfig.sol` | 118 |
| `src/presale/PresaleLimits.sol` | 34 |
| `src/presale/PresalePhases.sol` | 153 |
| `src/presale/PresalePricing.sol` | 40 |
| `src/presale/PresaleViews.sol` | 72 |
| **Total (17 files)** | **1,388** |

OpenZeppelin 5.7.0's `VestingWallet` and `VestingWalletCliff` are also included, only as far as the custodians use them. The two `VestingWallet` contracts for the treasury and the reserve have no code of their own in `src/`: the deployment script deploys them, and it did not exist yet at the audited commit.

### Out of scope
- `lib/` (OpenZeppelin and forge-std; the library is trusted, except as stated above).
- `test/` (used as evidence, not audited).
- `script/`: empty at the audited commit. The deployment script was written later.
- The dApp (separate, private repository): it did not exist at the audited commit.
- The original prototype, which is not included in this repository: its findings are covered in section 7.

---

## 4. Methodology and tools

### Versions (obtained with the commands shown on 2026-12-21)

| Tool | Version | How it was obtained |
|---|---|---|
| Foundry (`forge`) | 1.10.1 (commit `7c15a1dd0ca75f2b4d6d7961ac55aacbe5cf6378`) | `forge --version` |
| Solidity | 0.8.24, EVM `cancun`, optimizer at 200 runs, `via_ir = true` | `foundry.toml` |
| Slither (`slither-analyzer`) | 0.11.6 | `slither --version` |
| crytic-compile | 0.4.2 | `pip show crytic-compile` |
| halmos | 0.3.3 | `halmos --version` |
| OpenZeppelin Contracts | 5.7.0, submodule at commit `cab19933c33c2ad1d4c7a84864a3601dddfd16f3` | `package.json` of `lib/openzeppelin-contracts` and `git describe --tags` (`v5.7.0`) |
| forge-std | v1.18.0, commit `429be6ed31a005436cf769b5919680a53d3cefac` | `git submodule status` |
| Aderyn | **Not used**: Cyfrin retired it on 2026-11-13 | `docs/audit/README.md`, section 3 |

### Steps
1. **Scope and understanding:** all of `src/` was read before using any tool. What each contract assumes about the others: `docs/audit/manual-review.md`, table on what each contract assumes about the others.
2. **Threat model:** `docs/SECURITY.md` (actors, assets, boundaries, owner table and accepted risks R1-R15).
3. **Static analysis:** Slither with all its detectors (102), with no exclusions or `slither-disable`. Each result was classified as a finding, a false positive with its reason, or informational (`docs/audit/findings-triage.md`).
4. **Manual review:** the project's security checklist applied to each contract, the main risk areas (reentrancy, oracle, arithmetic, access control, non-standard tokens, front-running, denial of service and `permit`), 9 concrete attacks and an attempt to break each invariant in `test/invariant/` (`docs/audit/manual-review.md`, sections 1 to 4).
5. **Light formal verification:** halmos on `VestingMath.vested` (`manual-review.md`, section 5).
6. **Consolidation (this report):** `src/` was read again at the audited commit to check the cited locations; Slither, the test suite, the invariants and halmos were re-run; and each historical fix was re-verified against the code and its test (section 7). This second reading found no new findings.

### Severity scale (impact × likelihood)

| Severity | Criterion |
|---|---|
| Critical | Permanent loss or lock of user funds, with no special conditions |
| High | Loss or lock of funds under realistic conditions, or breakage of the distribution |
| Medium | Limited loss, temporary lock, or damage that requires a privileged actor |
| Low | Deviation from good practice with minor impact |
| Informational | No exploitation scenario; quality or gas |

The finding ID prefixes come from the original Spanish report: C (Critical), A (High), M (Medium), B (Low), I (Informational). A finding without a concrete exploitation scenario is classified as Informational.

### Commands run for the consolidation and actual result (2026-12-21, audited commit)

| Command | Result |
|---|---|
| `slither . --fail-high` | Exit code **0**; `51 contracts with 102 detectors, 22 result(s) found` |
| `forge test` | **440 passed, 0 failed, 1 skipped** (the fork test: `SEPOLIA_RPC_URL` is not set), 36 suites |
| `forge test --match-test '<the 47 tests of section 7>'` | **47 passed, 0 failed**, 10 suites |
| `forge test --match-path 'test/invariant/*'` | 3 suites green: 7 + 7 invariants (I1-I7 in `InvariantsTest` and `InvariantsSoldOutTest`) and 6 in `PresaleAdminInvariantTest`, plus 2 handler coverage tests |
| `halmos --contract VestingMathHalmosTest` | `2 passed; 0 failed` |
| `forge fmt --check` | No differences |

---

## 5. System overview and trust assumptions

### Contracts

| Contract | What it does | Who calls it | What it assumes |
|---|---|---|---|
| `PokToken` (`src/PokToken.sol`) | ERC-20 with `permit`. Mints the 100,000,000 POK in the constructor, distributed among the custodians ([Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution)); no owner, `mint`, `burn` or pause ([Token without owner](DESIGN_DECISIONS.md#token-without-owner)). | Any holder. | That the deployment passes it the custodians and amounts of `docs/TOKENOMICS.md`. It only checks that the lengths match, that there is no zero address and that the sum is exact (`:28-35`). |
| `Presale` (`src/Presale.sol` and `src/presale/*.sol`) | Sale in 3 phases with USDT, USDC or ETH (Chainlink oracle), per-wallet limits in USD, `minTokensOut`, blacklist and pause (purchases only). Claim with 20% at the TGE and the rest linear over 180 days (90 days since a change made after the audit, see [Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)). Withdrawal of unsold tokens after the end. | Buyers and owner. | That the sale token is a standard ERC-20 and that the contract receives at least `maxSellingAmount`; that USDT and USDC are worth 1 USD and charge no fee; that the feed has 8 decimals; that the funds receiver accepts ETH. |
| `TeamVesting` (`src/TeamVesting.sol`) | `VestingWalletCliff` with a 365-day cliff and a duration of 1,095 days. | Anyone (`release`); it always pays the owner. | That it receives its 15,000,000 POK from the token constructor and that its start is the `claimStart` of `Presale` ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)). Nothing checks this on-chain. |
| Treasury and reserve `VestingWallet` (OpenZeppelin, outside `src/`) | Treasury: 25,000,000 POK over 730 days from `T`. Reserve: 10,000,000 POK starting at `T + 180 days` with duration 0. | Anyone (`release`); it pays the owner. | Same as `TeamVesting`. **Not deployed yet at the audited commit:** they depended on the deployment script, which did not exist. |

Distribution and schedules: `docs/TOKENOMICS.md`, sections 2 and 3. `T` is the TGE.

### Trust assumptions (summary of `docs/SECURITY.md`, sections 5 and 6)
- **Owner of `Presale`:** can add and remove accounts from the blacklist, pause and resume purchases, set the TGE once within `[max(endingTime, now), endingTime + 30 days]`, withdraw the surplus POK after `endingTime` and withdraw any ERC-20 other than the sale token. It **cannot** mint, withdraw the amount owed, prevent `claim`, move the TGE once set, or change prices, caps, dates, limits, receiver, oracle or payment tokens.
- **Oracle:** any positive price less than 2 hours old with `answeredInRound >= roundId` is accepted (R13).
- **Funds receiver:** it is immutable. If it reverts, ETH purchases are blocked, but not stablecoin purchases or `claim`.
- **Deployment script:** the precomputed token address, the nonce, each custodian receiving what `docs/TOKENOMICS.md` states and the TGE alignment all depend on it (R10, R11). It did not exist yet at the audited commit.

---

## 6. Findings, from highest to lowest severity

There are no Critical, High or Medium findings. The seven findings come from the manual review (`docs/audit/manual-review.md`, section 6). No Slither result is a finding (`docs/audit/findings-triage.md`). The cited lines were checked at the audited commit and match the current code.

### [B-01] Stablecoins are always valued at 1 USD, regardless of a loss of parity
- **Severity:** Low · **Status:** Accepted
- **Severity rationale:** the impact is limited to the project's funds, not the buyers', and the likelihood is low: it requires an external depeg of the accepted stablecoin. No privileged actor is needed.
- **Location:** `src/presale/PresalePricing.sol`, function `_stableUsdValue` (lines 27-33); `src/libraries/PresaleMath.sol`, function `stableToUsd18` (lines 57-59).
- **Description:** a payment in USDT or USDC is credited at its amount scaled to 18 decimals, without an oracle. `docs/SECURITY.md` documents the assumption that they charge no fee (section 5), but at the time of the manual review it did not state the 1:1 parity assumption or include it among the accepted risks.
- **Scenario:** 1) the accepted stablecoin trades at 0.90 USD; 2) a buyer pays 5,000 units (4,500 real USD); 3) `buyWithStable` credits 5,000 USD and allocates the corresponding POK; 4) the receiver gets an asset worth 10% less than the credited amount.
- **Impact:** the project sells POK below the phase price while the depeg lasts, and the per-wallet limit is measured in nominal USD. **Environment:** on Sepolia the stablecoins are test tokens with no value (`MockERC20` in the plan at the audited commit), so the real impact is nil. The severity is assigned based on the code.
- **Recommendation:** accept it as risk R15 ("1:1 parity of the stablecoins") in the table of section 7 of `docs/SECURITY.md`, with the reason: testnet, test stablecoins and no stablecoin oracle, for simplicity. The alternative in code (USDC/USD and USDT/USD feeds with their own staleness check) adds two external dependencies with no value for the demo.
- **Resolution:** **Accepted** by the project owner on 2026-12-21. Recorded as risk R15 in `docs/SECURITY.md`, section 7, with the reason given in the recommendation. No changes in `src/`.

### [I-01] At exactly `endingTime`, and between the end of the last phase and `endingTime`, a purchase reverts with `SoldOut`, not `SaleEnded`
- **Severity:** Informational · **Status:** Accepted
- **Rationale:** there is no loss scenario; it only affects the error message and the quote shown by the dApp.
- **Location:** `src/presale/PresaleBuy.sol`, `_checkBuyer` (line 49, `block.timestamp > endingTime`), versus `src/presale/PresalePhases.sol`, `_nextOpenPhase` (line 100, `block.timestamp >= endTime`), and its constructor (line 64, `endTime <= endingTime`); `src/presale/PresaleViews.sol`, `_saleBlocker` (line 68).
- **Description:** the effective purchase window ends at the `endTime` of the last phase, which is never later than `endingTime`. In that gap `_checkBuyer` lets the purchase through and `_previewAllocation` returns `SoldOut` even if there is cap left, and the views show `SoldOut` instead of `Ended`. The test at `test/unit/ClaimEdge.t.sol:133` pins this behavior and also shows that the "accepted edge case" recorded in an internal design document (purchase and claim in the same second) is unreachable.
- **Scenario:** there is no exploitation. Example: with the last phase ending at `endingTime`, a purchase in that second reverts with `SoldOut`.
- **Impact:** diagnostics and interface only.
- **Recommendation:** have the dApp treat `SoldOut` with free cap as "sale ended", and correct that mention in the internal design document. `src/` does not need to change.
- **Resolution:** Accepted on 2026-12-21: it does not justify reopening `src/`. The recommended action is left for the dApp and the documentation.

### [I-02] With a fee-on-transfer token, the full amount is credited
- **Severity:** Informational · **Status:** Accepted
- **Rationale:** the payment tokens are immutable and chosen by the deployer, so an attacker has no way to introduce a token with a fee. The assumption is already documented in `docs/SECURITY.md`, section 5.
- **Location:** `src/presale/PresaleBuy.sol`, `buyWithStable` (lines 24-27).
- **Description:** `amount_` is credited, not what reaches the receiver. The manual review demonstrated it with a temporary PoC (`feeOnTransferCreditsFullAmount`): with a 1% fee, a purchase of 1,000 units credits 1,000 USD and the receiver gets 990.
- **Scenario:** only if the deployer configures a stablecoin with a fee.
- **Impact:** the project receives less USD than credited; the buyer loses nothing.
- **Recommendation:** have the deployment script deploy only test stablecoins without a fee, as already planned. Measuring the balance received is not worth it.
- **Resolution:** Accepted on 2026-12-21 as a deployment assumption, already stated in `docs/SECURITY.md`, section 5.

### [I-03] I7 and `presaleHoldsNoStables` break outside the handler; forced ETH is stuck
- **Severity:** Informational · **Status:** Accepted
- **Rationale:** no impact on accounting, purchases or claims; only whoever forces the ETH loses it.
- **Location:** `test/invariant/InvariantsBase.t.sol:133-137`, `test/invariant/PresaleAdmin.invariant.t.sol:109-112`. `Presale` has no `receive` or ETH withdrawal (`src/presale/PresaleAdmin.sol`).
- **Description:** ETH sent with `selfdestruct` and stablecoins sent with a direct `transfer` increase the presale's balance. The ETH is not recoverable; the owner can recover the stablecoins with `emergencyERC20Withdraw`. Both invariants (the presale never holds ETH or stablecoins) hold only for the contract's own flows. Demonstrated with a temporary PoC (`forcedEthIsStuck`).
- **Scenario:** a third party forces 1 ETH into the presale, and that ETH stays there forever.
- **Impact:** none for users or the project, except for the sender.
- **Recommendation:** reword the comment of both invariants so that they do not read as a global property.
- **Resolution:** Accepted on 2026-12-21: it does not affect `src/`. The recommended action is left for the tests.

### [I-04] Some reverts are a `Panic` instead of a custom error
- **Severity:** Informational · **Status:** Accepted
- **Rationale:** they all revert anyway; only the diagnostics change.
- **Location:** `src/presale/PresalePricing.sol`, `getEtherPrice` (line 20: `updatedAt` in the future, `Panic(0x11)`; line 22 with `src/libraries/PresaleMath.sol:73`: price that overflows when scaled, `Panic(0x11)`); `src/presale/PresalePhases.sol`, `phases` (lines 75-77: index ≥ 3, `Panic(0x32)`).
- **Description:** the project's rule is to use custom errors. The tests that pin this behavior are `test_oracleFutureTimestampRevertsWithPanic` and `test_oraclePriceOverflowRevertsWithPanic`, in `test/fuzz/Presale.fuzz.t.sol`, and they passed during the consolidation.
- **Scenario:** there is no exploitation.
- **Impact:** diagnostics only (dApp messages).
- **Recommendation:** optional: `updatedAt > block.timestamp` → `StaleOraclePrice`, and in `phases` the same check as in `getPhase`. It does not justify reopening `src/` on its own.
- **Resolution:** Accepted on 2026-12-21: it is an optional improvement that does not justify reopening `src/`.

### [I-05] The `Presale` constructor does not reject repeated addresses
- **Severity:** Informational · **Status:** Accepted
- **Rationale:** it can only be caused by a configuration mistake in the deployment itself, with immutable, public parameters that can be verified before using the contract.
- **Location:** `src/presale/PresaleConfig.sol`, constructor (lines 75-78).
- **Description:** only the zero address is rejected. A temporary PoC (`constructorAcceptsRepeatedAddresses`) deployed with `saleToken == usdt == usdc`. `fundsReceiver == presale` is not rejected either: in that case ETH purchases would revert and stablecoins would stay in the presale, recoverable by the owner.
- **Scenario:** only with a mistake in the deployment script.
- **Impact:** a misconfigured presale that would have to be redeployed.
- **Recommendation:** have the deployment script check, before deploying, that the five addresses are distinct and that the receiver is not the presale.
- **Resolution:** Accepted on 2026-12-21: the parameters are immutable and verifiable. The recommended action is left for the deployment script.

### [I-06] Gaps in the invariant suite
- **Severity:** Informational · **Status:** Accepted
- **Rationale:** it is about test quality; there is no exploitation scenario.
- **Location:** `test/invariant/` (details in `docs/audit/manual-review.md`, section 4, on the gaps in the invariants and the handler).
- **Description:** the per-wallet limit invariant is missing (`usdContributed ≤ maxPerWalletUsd`, covered only by fuzzing). The handler always uses `minTokensOut = 0`, does not move the oracle, does not change the owner and does not include external buyers. There are no invariants for the vesting contracts either.
- **Scenario:** there is no exploitation.
- **Impact:** fewer automated guarantees on those paths.
- **Recommendation:** optional: invariants for the per-wallet limit, random `minTokensOut` and an action that moves the feed.
- **Resolution:** Accepted on 2026-12-21: it is about test quality. The recommended extension is optional.

**About the statuses.** None of these seven findings was fixed in `src/`: the code did not change between `00314b2` and the audited commit. The auditor does not accept risks on behalf of the project: the project owner accepted all seven on 2026-12-21, with the reason given in each resolution, and B-01 became risk R15 in `docs/SECURITY.md`. In `docs/audit/manual-review.md` (written before that decision) they still appear as open. The recommended actions of the Informational findings are improvements for later work, not conditions of the acceptance.

---

## 7. Historical findings of the original prototype

The presale started from a prototype: a single 241-line `Presale` contract (Solidity 0.8.24, Foundry, OpenZeppelin v5) with 28 unit and fuzz tests over mocks, and with no token contract, vesting or deployment scripts. An analysis dated 2026-12-19 recorded 24 findings in it. Neither the prototype nor that analysis is included in this repository, so this section states what each finding meant.

Each prototype finding was checked against the code at the audited commit. The code was reorganized into modules after most of the fixes ([Modular presale](DESIGN_DECISIONS.md#modular-presale)); the cited lines are those of the audited commit and match the current code. The tests marked with ✔ passed during the consolidation (run of 47 tests, section 4). The original report also listed the commit of each fix; those commits exist only in the private development repository and are omitted here.

**Note on the original analysis.** That document describes the prototype and marked quality items Q5 to Q10 as pending. All of them are resolved in this code (table 7.3).

### 7.1 Critical

| # | Prototype finding | Status | How the code resolves it | Test that covers it |
|---|---|---|---|---|
| C1 | Incorrect phase logic: it compared the global amount sold with the cap of each phase, computed the price before switching phase, did not split a purchase between two phases, advanced only one phase per transaction and panicked with index 3. | Fixed | `src/presale/PresalePhases.sol`: `_previewAllocation` (110-147) walks the open phases and allocates with `PresaleMath.fillPhase` (`src/libraries/PresaleMath.sol:40-50`); `_nextOpenPhase` (96-104) skips several expired or full phases with the loop bounded to 3; `_applyAllocation` (82-93) adds per phase. If the phases run out, the result is `SoldOut`, not a panic (118-122). | ✔ `test/unit/Phases.t.sol`: `test_purchaseCrossingPhaseIsSplit`, `test_skipsSeveralExpiredPhases`, `test_soldOutLastPhaseNoPanic`, `test_overbuyingBeyondCapReverts`; invariants I1, I2 and I5 |
| C2 | `emergencyERC20Withdraw` let the owner withdraw the buyers' tokens (rug pull). | Fixed | `src/presale/PresaleAdmin.sol`, `emergencyERC20Withdraw` (58-62): reverts with `SaleTokenNotWithdrawable` if the token is the sale token (line 59) ([Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers)). | ✔ `test/unit/PresaleAdmin.t.sol`: `test_emergencyWithdrawSaleTokenReverts`; invariant `invariant_ownerNeverTakesOwed` |
| C3 | Constructor without validations: zero prices, zero addresses, dates in the past, caps that do not add up to the total, unordered phases. | Fixed | `src/presale/PresaleConfig.sol`, constructor (75-88): zero addresses, start in the past, window, zero `maxSellingAmount`, limits, decimals ≤ 18. `src/presale/PresalePhases.sol`, constructor (49-65): non-zero cap and price, packing ranges, ordered phases, end ≤ `endingTime` and sum of caps = `maxSellingAmount`. The limit checks (`InvalidBuyLimits`) and the `uint96`/`uint32` range checks were added after the first fix. | ✔ `test/unit/Presale.t.sol` (9) and `test/unit/PresaleLimits.t.sol` (2): the 11 `test_constructorRejects*` tests (zero address, zero price and cap, unordered phases, different sum, phase after the end, start in the past, invalid window, zero maximum, limits) |
| C4 | Oracle without protections: price ≤ 0, stale price, incomplete round. | Fixed | `src/presale/PresalePricing.sol`, `getEtherPrice` (16-23): `price > 0` (19), `updatedAt != 0` and age ≤ 2 h (20), `answeredInRound >= roundId` (21). The L2 sequencer check does not apply on Sepolia. | ✔ `test/unit/Presale.t.sol`: `test_oracleNegativeOrZeroReverts`, `test_oracleZeroTimestampReverts`, `test_oracleStaleReverts`, `test_oracleStalenessBoundary`, `test_oracleStaleRoundReverts`; `test/fuzz/Presale.fuzz.t.sol`: `test_oracleStalenessAtExactLimit` |

### 7.2 Medium

| # | Prototype finding | Status | How the code resolves it | Test that covers it |
|---|---|---|---|---|
| M1 | No slippage protection: the ETH price or the phase can change between signing and execution. | Fixed | `src/presale/PresaleBuy.sol`, `_processBuy` (line 63): `InsufficientTokensOut` if `tokens < minTokensOut_`, common to both purchases (25, 37). | ✔ `test/unit/PresaleLimits.t.sol`: `test_minTokensOutStable`, `test_minTokensOutEther` |
| M2 | No per-wallet limits: a whale can take over a phase. | Fixed | `src/presale/PresaleLimits.sol`, `_checkWalletLimits` (29-33): minimum purchase and cumulative maximum in USD, before the allocation (`PresaleBuy.sol:57`), recorded at `:67` ([Per-wallet limits](DESIGN_DECISIONS.md#per-wallet-limits)). | ✔ `test/unit/PresaleLimits.t.sol`: `test_maxAcrossPhaseBoundary` |
| M3 | Claim without vesting or a TGE date separate from the end of the sale: everything was released when the sale ended. | Fixed | `src/presale/PresaleClaim.sol`: `claim` (42-55), `_setClaimStart` (79-90, once and at most `endingTime + 30 days`), `_effectiveClaimStart` (93-96, automatic TGE), `_claimable` (100-104); `src/libraries/VestingMath.sol`, `vested` (20-25): 20% at the TGE and the rest linear over 180 days ([Bounded and automatic TGE](DESIGN_DECISIONS.md#bounded-and-automatic-tge); 90 days since a change made after the audit, see [Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)). | ✔ `test/unit/Claim.t.sol`: `test_vestingMilestones`, `test_setClaimStartAfterLimitReverts`; halmos (2 endpoint properties) |
| M4 | `claim()` with a zero balance did not revert. | Fixed | `src/presale/PresaleClaim.sol`, `claim` (line 47): `NothingToClaim`. | ✔ `test/unit/Claim.t.sol`: `test_walletWithoutPurchasesNothingToClaim` |
| M5 | No safe way to recover unsold tokens. | Fixed | `src/presale/PresaleAdmin.sol`, `withdrawUnsold` (44-55): only after `endingTime` (45) and only `balance - (totalSold - totalClaimed)` (47-51) ([Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers)). | ✔ `test/unit/PresaleAdmin.t.sol`: `test_withdrawUnsoldBeforeEndReverts`, `test_withdrawUnsoldAfterEndLeavesOwedForClaims`; invariants I3 and `invariant_balanceCoversOwed` |
| M6 | Unnecessary `emergencyETHWithdraw`: the ETH is forwarded to the receiver within the purchase itself. | Fixed | `Presale` has no `receive`, `fallback` or ETH withdrawal. `buyWithEther` forwards `msg.value` to the receiver in the same transaction (`src/presale/PresaleBuy.sol:39-40`). The function was left out when the prototype was migrated: it never existed in this project's `src/`. | ✔ `test/unit/Presale.t.sol`: `test_buyWithEtherTransferFailReverts`; code reading (`grep` finds no `receive`) |
| M7 | No `ReentrancyGuard` or `Pausable`. | Fixed | `nonReentrant` on `buyWithStable` and `buyWithEther` (`PresaleBuy.sol:20, 33`), `claim` (`PresaleClaim.sol:42`), `withdrawUnsold` and `emergencyERC20Withdraw` (`PresaleAdmin.sol:44, 58`); `whenNotPaused` only on purchases (`PresaleBuy.sol:21, 33`). | ✔ `test/unit/ReentrancyEth.t.sol` (3 tests), `test/unit/ClaimEdge.t.sol`: `test_claimIsNotReentrantThroughTokenHook`, `test/unit/PresaleAdmin.t.sol`: `test_pauseBlocksBuysButNotClaim` |
| M8 | One-step Ownable. | Fixed | `src/presale/PresaleAdmin.sol:15` inherits `Ownable2Step`. (`renounceOwnership` is still available: accepted risk R9.) | ✔ `test/unit/Presale.t.sol`: `test_ownable2Step` |
| M9 | Same error for "not started" and "already ended". | Fixed | `src/presale/PresaleBuy.sol`, `_checkBuyer`: `SaleNotStarted` (48) and `SaleEnded` (49). Nuance in I-01. | ✔ `test/unit/Presale.t.sol`: `test_buyBeforeStartReverts`, `test_buyAfterEndReverts` |
| M10 | It was not verified that the contract received exactly the cap (tokens with a fee). | Fixed (in a different way) | The token is minted directly to the presale in the `PokToken` constructor (`src/PokToken.sol:27-35`, [Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution)), and purchases revert with `PresaleNotFunded` while the balance is below `maxSellingAmount` (`src/presale/PresaleBuy.sol:50-51`). | ✔ `test/unit/Presale.t.sol`: `test_buyWithStableUnfundedReverts`, `test_buyWithEtherUnfundedReverts` |

### 7.3 Quality and maintenance

| # | Prototype finding | Status | How the code resolves it | Re-verification |
|---|---|---|---|---|
| Q1 | Variables that should be `immutable` | Fixed | `src/presale/PresaleConfig.sol:13-49`: addresses, limits, dates and decimals are `immutable`. | Code reading |
| Q2 | `phases` as an array with magic indices | Fixed | `struct Phase` (`src/interfaces/IPresale.sol:25`); in storage, packed `PhaseData` (`src/presale/PresalePhases.sol:17-22`, [Packed storage](DESIGN_DECISIONS.md#packed-storage)). | Code reading; `test/unit/PresaleStorageRanges.t.sol` |
| Q3 | Events without `indexed`; no events for phase, blacklist and withdrawal | Fixed | `src/interfaces/IPresale.sol:120-141` (`TokenBuy`, `PhaseChanged`, `Blacklisted`, `UnsoldWithdrawn`, `EmergencyWithdraw`, with `indexed`); `src/interfaces/IPresaleClaim.sol:14-18`. | ✔ `test/unit/PresaleAdmin.t.sol`: `test_blacklistEvents` |
| Q4 | Test that used an EOA as token, stablecoin and feed | Fixed | `test/mocks/MockERC20.sol`, `test/mocks/MockAggregator.sol`. | Code reading |
| Q5 | `require` with strings | Fixed | 37 custom errors in `src/interfaces/IPresaleErrors.sol` and 0 `require(` in `src/` (`grep`) ([Custom errors](DESIGN_DECISIONS.md#custom-errors)). | `grep -rn "require(" src` → 0 |
| Q6 | Stablecoin `decimals()` read on every purchase | Fixed | Read once in the constructor (`src/presale/PresaleConfig.sol:85-88, 100-101`); the immutable is used afterwards (`src/presale/PresalePricing.sol:29-30`). The first version migrated from the prototype still read it on every purchase; it was fixed later. | ✔ `test/unit/PresaleStorageEdge.t.sol`: `test_decimalsChangeAfterDeployDoesNotAlterPricing` |
| Q7 | Imports with paths relative to `lib/` | Fixed | `remappings.txt:1` (`@openzeppelin/=lib/openzeppelin-contracts/`). | Code reading |
| Q8 | `out/` and `cache/` in git; `lib/` without submodules | Fixed | `.gitignore` excludes `out/` and `cache/`; `.gitmodules` with OpenZeppelin and forge-std. | `git submodule status` |
| Q9 | `foundry.toml` without solc, optimizer, fuzz, invariants or RPC | Fixed | `foundry.toml`: `solc = "0.8.24"`, optimizer at 200 runs, `[fuzz]`, `[invariant]`, `[rpc_endpoints]`; `via_ir` was added later. | Reading of `foundry.toml` |
| Q10 | No fork tests, invariants or coverage | Fixed | `test/invariant/`, `test/fork/PresaleFork.t.sol` and a 95% coverage threshold in CI. | ✔ invariants green; the fork test was not run (no `SEPOLIA_RPC_URL`); coverage was not measured again (section 10) |

### 7.4 Re-verification

| Finding | How it was re-verified (2026-12-21, audited commit) | Result |
|---|---|---|
| C1 | 4 tests in `Phases.t.sol` and invariants I1, I2 and I5 | Pass |
| C2 | `test_emergencyWithdrawSaleTokenReverts` and `invariant_ownerNeverTakesOwed` | Pass |
| C3 | 11 `test_constructorRejects*` tests | Pass |
| C4 | 6 `test_oracle*` validation tests (and 2 `Panic` tests, I-04) | Pass |
| M1 | `test_minTokensOutStable`, `test_minTokensOutEther` | Pass |
| M2 | `test_maxAcrossPhaseBoundary` | Passes |
| M3 | `test_vestingMilestones`, `test_setClaimStartAfterLimitReverts`, halmos | Pass |
| M4 | `test_walletWithoutPurchasesNothingToClaim` | Passes |
| M5 | `test_withdrawUnsoldBeforeEndReverts`, `test_withdrawUnsoldAfterEndLeavesOwedForClaims`, I3 | Pass |
| M6 | Code reading (no `receive`/`fallback`/ETH withdrawal) and `test_buyWithEtherTransferFailReverts` | Confirmed / passes |
| M7 | 3 tests in `ReentrancyEth.t.sol`, `test_claimIsNotReentrantThroughTokenHook`, `test_pauseBlocksBuysButNotClaim` | Pass |
| M8 | `test_ownable2Step` | Passes |
| M9 | `test_buyBeforeStartReverts`, `test_buyAfterEndReverts` | Pass |
| M10 | `test_buyWithStableUnfundedReverts`, `test_buyWithEtherUnfundedReverts` | Pass |
| Q1-Q10 | Code reading, `grep`, `test_blacklistEvents`, `test_decimalsChangeAfterDeployDoesNotAlterPricing` | Confirmed / pass |
| B-01, I-01 to I-06 (this audit; nothing was fixed in `src/`) | Reading of the cited lines at the audited commit; `test_oracleFutureTimestampRevertsWithPanic` and `test_oraclePriceOverflowRevertsWithPanic` (I-04) | Still present, as described (status: Accepted) |

---

## 8. Accepted centralization risks

Consistent with `docs/SECURITY.md`, section 7. The table states which mechanism exists in `src/` and what depends on the deployment. That these risks are accepted does not make them minor: the reason for accepting them is that this is a testnet demo.

| Risk | Mechanism in the code (audited commit) | What the owner can and cannot do | Reason for acceptance | Ref. |
|---|---|---|---|---|
| **Blacklist** | `blackList` / `removeBlacklist` (`src/presale/PresaleAdmin.sol:19-26`), checked only in `_checkBuyer` (`src/presale/PresaleBuy.sol:47`) | Prevent any account from buying, without limit, even by front-running its transaction. It does **not** affect `claim` or confiscate anything. | Moderation tool for the demo, limited to purchases. | R4; [Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers) |
| **Pause** | `pause` / `unpause` (`PresaleAdmin.sol:34-41`); `whenNotPaused` only on `buyWithStable` and `buyWithEther` (`PresaleBuy.sol:21, 33`) | Stop purchases with no time limit. It does **not** extend the sale (`endingTime` and the phase ends cannot be changed) and does **not** affect `claim` or `withdrawUnsold`. | Emergency brake; no cap because it never affects `claim`. | R5; [Limits on owner powers](DESIGN_DECISIONS.md#limits-on-owner-powers) |
| **`setClaimStart`** | `setClaimStart` (`PresaleAdmin.sol:29-31`) → `_setClaimStart` (`src/presale/PresaleClaim.sol:79-90`): once only, within `[max(endingTime, now), endingTime + 30 days]`. If never called, automatic TGE at `endingTime + 30 days` (`:93-96`) | Delay the buyers' TGE up to 30 days after the end. It **cannot** move it once set or hold it back beyond the cap. Edge case: it can set it again with the same value after the automatic TGE, with no effect (`manual-review.md`, I8). | The cap and the automatic TGE prevent holding tokens back indefinitely. In the planned deployment the script sets it ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)). | R6, R10; [Bounded and automatic TGE](DESIGN_DECISIONS.md#bounded-and-automatic-tge), 0011 |
| **Unlocked liquidity** | **There is no mechanism in `src/`**: the 20,000,000 POK of liquidity are just another recipient in the `PokToken` constructor (`src/PokToken.sol:27-35`), without a custodian contract | According to the parameter table, the recipient is the deployer EOA: free from the TGE. | No extra code; a pool with locked LP tokens remains a candidate for phase 2 of the project (`docs/TOKENOMICS.md`, section 7). | R3; [Atomic distribution](DESIGN_DECISIONS.md#atomic-distribution) |
| **EOA owner** | `Ownable(msg.sender)` in the constructor (`src/Presale.sol:44`) and `Ownable2Step` (`PresaleAdmin.sol:15`). That it is an EOA is decided by the deployment (`docs/DEPLOYMENT.md`, "Parameters"), not by the code | A single key controls all the functions in the owner table (`docs/SECURITY.md`, section 6). If it is compromised, the attacker gets those powers, but not the balance owed. The same EOA is the beneficiary of team, treasury and reserve (R2). `renounceOwnership` would lock the unsold tokens forever (R9). | Testnet; a multisig or a timelock adds no value to the demo. | R1, R2, R9 |
| **Community reserve window** (`docs/TOKENOMICS.md`, section 6) | **There is no code in `src/`**: the reserve is an OpenZeppelin `VestingWallet` (start `T + 180 days`, duration 0) deployed by the deployment script, which did not exist yet at the audited commit. There were only tests (`test/unit/CommunityReserve.t.sol`, `test/mocks/MockAirdrop.sol`) | Until `T + 180 days` nobody can move the 10,000,000 POK. The EOA is its owner: if it does not transfer the ownership to the airdrop contract **before** the lock expires, it can claim them for itself. | The airdrop is a separate project (phase 2) that does not exist yet. | R7 |

Other accepted risks in `docs/SECURITY.md` that are not owner centralization risks: R8 (one-step ownership of the vesting wallets), R11 (nonce-sensitive deployment), R12 (per-wallet limit that can be bypassed and faucet stablecoins), R13 (trust in the oracle), R14 (no third-party audit) and R15 (1:1 parity of the stablecoins, finding B-01).

---

## 9. Tool results and false positives

The results in this section are those of the audited commit.

### Slither 0.11.6
It was re-run on the audited commit (`slither . --fail-high`): **exit code 0**, 51 contracts analyzed with 102 detectors and **22 results** from the same 6 detectors as in the original run on `5080016` (identical `src/`). The full per-result triage is in [`docs/audit/findings-triage.md`](audit/findings-triage.md), and the raw report in `docs/audit/slither-report.md`.

| Detector | Slither severity | Results | Triage |
|---|---|---|---|
| `incorrect-equality` | Medium | 2 | 2 false positives (`== 0` comparisons on the contract's own amounts, not on balances that can be manipulated) |
| `uninitialized-local` | Medium | 4 | 4 false positives (accumulators that start at 0, variable assigned in every valid branch, memory array fully populated) |
| `unused-return` | Medium | 1 | 1 false positive (only `startedAt` from `latestRoundData` is discarded; the other four values are validated) |
| `timestamp` | Low | 9 | 9 informational (windows, phases, vesting and oracle are time-based by design) |
| `low-level-calls` | Informational | 1 | 1 informational (`call{value}` to the receiver, with the result checked, CEI and `nonReentrant`) |
| `naming-convention` | Informational | 5 | 5 false positives (getters of UPPERCASE constants) |
| **Total** | | **22** | **0 findings, 12 false positives, 10 informational** |

**There are no High results.** The 7 Medium ones are justified as false positives, with their reason, in `findings-triage.md`. No detector is excluded and there are no `slither-disable` comments in `src/`. In CI, the `contracts` job runs `slither . --fail-high` (only on `main`; its result was still pending when this report was written).

### Aderyn
Not run: it is a retired tool (`docs/audit/README.md`, section 3). Its usual detectors were reviewed by hand (`manual-review.md`, section 7).

### Invariants (`test/invariant/`)
The 13 distinct invariants (I1-I7 in two suites and 6 in `PresaleAdmin.invariant.t.sol`) pass with the repository configuration (`runs = 256`, `depth = 50`). An attempt was made to break each one with concrete sequences (`manual-review.md`, section 4): all of them hold for the contract's flows. I7 and `presaleHoldsNoStables` do not hold as a global property (forced ETH and direct transfers; I-03). The gaps in the suite are in I-06.

### halmos 0.3.3 (`VestingMath.vested`)
`test/fuzz/VestingMath.halmos.t.sol`: `2 passed; 0 failed` during the consolidation. The two proven properties concern **the endpoints** (exact total from the end of vesting onwards, and `⌊total · 2,000 / 10,000⌋` at the TGE) and do not cover the linear segment. `vested ≤ total` and monotonicity exhausted the solver's time (TIMEOUT at 120 s) and were removed from the file. Those two properties **have no formal proof**: they rest on fuzzing (`test/fuzz/VestingMath.fuzz.t.sol`) and on the reasoning of attack 3 in `manual-review.md`, section 3 (claiming more than was purchased by combining claims at different times).

### Tests
`forge test`: 440 passed, 0 failed, 1 skipped (fork, no `SEPOLIA_RPC_URL`).

### Current code
Re-run on 2026-12-24 on the `src/` of this repository, as a check of the translation. It is not a new audit:

- **`forge test`:** 495 passed, 0 failed, 1 skipped (fork, no `SEPOLIA_RPC_URL`). With an RPC, the fork suite gives 4 passed, 0 failed.
- **Coverage:** 100% of lines and branches in every contract in `src/`.
- **Slither 0.11.6:** 25 results, 0 high; the report is identical to the one obtained from the development repository on the same day. They are the 22 triaged results plus three in the test stablecoin, triaged in the appendix of [`findings-triage.md`](audit/findings-triage.md).
- **halmos 0.3.3:** `2 passed; 0 failed`, with the same limits stated above.
- **Equivalence with the development repository:** same ABI, storage layout and bytecode without metadata for all the contracts in `src/`.

---

## 10. Limitations: what could not be verified

These limitations describe the state at the audited commit. What changed afterwards is in "Changes after the audit".

- **No third-party audit** (R14). This is a self-audit, carried out by the same workflow that produced the code.
- **No deployment.** The deployment script did not exist and there were no contracts deployed on Sepolia. The following could not be verified: the precomputed token address and the nonce order (R11); that each custodian receives what `docs/TOKENOMICS.md` states (30,000,000 / 25,000,000 / 20,000,000 / 15,000,000 / 10,000,000 POK); `setClaimStart(T)` before any `transferOwnership`; `presale.claimStart() == team.start()` (R10); the real configuration of the treasury and reserve `VestingWallet` contracts; the checks of I-05; or the verification on Etherscan. Attack 8 of the manual review (altered nonce) was only demonstrated in a simulated test.
- **No dApp.** Nothing from the dApp checklist was reviewed (approvals, `chainId`, CSP, simulation, `npm audit`), nor the use of `permit` from the interface.
- **Real oracle.** The fork test (`test/fork/PresaleFork.t.sol`) was not run during the consolidation because `SEPOLIA_RPC_URL` was missing. `docs/TOKENOMICS.md` (section 4) says that the heartbeat of the Sepolia feed (3,600 s) was checked on 2026-12-20 with that test. `manual-review.md` (section 7) says that it was not checked during the manual review. This report did not check it again.
- **Coverage.** `forge coverage` was not measured again during the consolidation: `src/` had not changed since CI measured it at the end of the gas optimization phase. `forge snapshot --check` was not run either.
- **Aderyn** was not run (retired). Its detectors were covered by hand, without a tool.
- **halmos** only covers the endpoints of `VestingMath.vested`. It does not cover `PresaleMath`, the allocation between phases or the contract state. `vested ≤ total` and monotonicity have no formal proof, and their TIMEOUTs cannot be reproduced from the repository (the functions were removed).
- **Temporary PoCs.** Several demonstrations of the manual review (`feeOnTransferCreditsFullAmount`, `forcedEthIsStuck`, `constructorAcceptsRepeatedAddresses`, `nonceShiftLeavesPresaleUnfunded`, `renounceKeepsClaimsAndLocksUnsold`, `setClaimStartAfterClaimOnlySameValue`, `frontRunCrossPhaseMinTokensOut`) were run in a file that was later deleted. They cannot be re-run from the repository and their result is recorded only in `manual-review.md`.
- **Invariants.** The attack sequences were reasoned about; invariant fuzzing uses `runs = 256` and `depth = 50`, and these were not increased.
- **Libraries.** OpenZeppelin 5.7.0 (`ERC20`, `ERC20Permit`, `SafeERC20`, `Ownable2Step`, `Pausable`, `ReentrancyGuard`, `SafeCast`, `VestingWallet`, `VestingWalletCliff`) and the 0.8.24 compiler with `via_ir` are trusted, without reviewing them beyond their use.
- **Market.** The parity of the stablecoins (B-01), tokens with a fee (I-02) and real MEV were reasoned about; no market behavior was measured.
- **OpenZeppelin version.** `git submodule status` shows `v4.8.0-1217-gcab19933` as the submodule description, while `package.json` and `git describe --tags` inside `lib/openzeppelin-contracts` give 5.7.0. 5.7.0 (commit `cab19933`) is taken as correct. The difference comes from how `git submodule status` picks the tag, not from the code.

## Changes after the audit

This report is closed against the audited commit and its body is not rewritten.

**Test stablecoins (2026-12-21).** The references to the Sepolia stablecoins as `MockERC20` with a faucet describe the plan in force at that commit. The test stablecoins were later implemented as `TestStable` (`src/test-tokens/TestStable.sol`, [Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins)), with no transfer fee or hooks, which meets the recommendation of finding I-02. The three new Slither results caused by that contract are classified in the annex of `docs/audit/findings-triage.md`.

**Out of scope (2026-12-21).** `script/Deploy.s.sol`, `script/HelperConfig.s.sol`, `src/test-tokens/TestStable.sol` and its interface `src/interfaces/ITestStable.sol` are later than the audited commit and **are outside the scope of this report**. The statement that `src/` does not change with respect to `00314b2` holds for the audited commit, not for later ones: since then `src/` includes `TestStable`. Those files only have the quality and security reviews done when they were written, and their tests (`test/integration/Deploy.t.sol` and the unit, fuzz and invariant tests of `TestStable`).

**Open Low finding in the deployment script.** The security review before the Sepolia deployment found no Critical or High findings and left one Low finding **Open**: if `PRIVATE_KEY` is exported, `Deploy.run()` uses it with priority over `--account --sender` without warning. Before deploying with a keystore, run `unset PRIVATE_KEY`.

**I-05 and the deployment script.** Finding I-05 left the check for repeated addresses to the deployment script. `script/Deploy.s.sol` does not check it explicitly: it deploys each contract itself, so their addresses differ by construction.

**Buyer vesting (2026-12-23).** `PresaleClaim.VESTING_DURATION` went from `180 days` to `90 days` ([Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)). The formula, the rounding, the 20% at the TGE and the 30-day cap of `setClaimStart` did not change. This change is later than the audited commit and was not part of this audit. Wherever the body of this report says that buyers vest over 180 days, the current code uses 90. The 180 days of the community reserve are a separate parameter and did not change.

**Deployment.** The system has since been deployed on Sepolia. The current addresses are in `deployments/sepolia.json` and the earlier deployment, which keeps the 180 days, is in `deployments/history/`. The limitations in section 10 were not re-evaluated against those deployments in this report.
