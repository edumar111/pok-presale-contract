# Triage of the static analysis results

> Self-audit, not a third-party audit. Commit `508001670d6a2741c3ebf2616b4b6b1583b5c67b` of the private development repository, 2026-12-20. Versions and commands in `README.md`.

Each result of the raw report is classified as:

- **Finding:** there is a concrete exploit or damage scenario; it gets a severity on the audit's scale (impact × likelihood, `docs/AUDIT.md`).
- **False positive:** the pattern the detector looks for is present, but the risk it describes does not exist in this code; the reason is given.
- **Informational:** the pattern is real and deliberate, with no exploit scenario; the reason for keeping it is explained.

The IDs are those of the original run. If a later run numbers its results differently, match them by detector and location.

Aderyn could not be run (`README.md`, section 3): this table only contains Slither results.

## Summary

| Tool | Results | Findings | False positives | Informational |
|---|---|---|---|---|
| Slither 0.11.6 | 22 | 0 | 12 | 10 |
| Aderyn | — (not run) | — | — | — |

By detector (Slither severity):

| Detector | Slither severity | Confidence | Results | Classification |
|---|---|---|---|---|
| `incorrect-equality` | Medium | High | 2 | 2 false positives |
| `uninitialized-local` | Medium | Medium | 4 | 4 false positives |
| `unused-return` | Medium | Medium | 1 | 1 false positive |
| `timestamp` | Low | Medium | 9 | 9 informational |
| `low-level-calls` | Informational | High | 1 | 1 informational |
| `naming-convention` | Informational | High | 5 | 5 false positives |
| **Total** | | | **22** | **0 findings, 12 false positives, 10 informational** |

**Exclusions and suppressions:** none. `slither.config.json` excludes no detectors (it only filters the out-of-scope paths: `lib/`, `test/`, `script/`) and there are no `slither-disable` comments in `src/`.

## Table by result

| ID | Detector | Location | Slither sev. | Classification | Reason |
|---|---|---|---|---|---|
| ID-0 | `incorrect-equality` | `src/presale/PresaleAdmin.sol:51` (`withdrawUnsold`, `amount == 0`) | Medium | False positive | The detector warns about strict equalities on balances that a third party can alter. `amount` is `balance - owed` (or 0) and the comparison only rejects an empty withdrawal. Sending POK to the contract makes `amount > 0`, which only lets the owner withdraw what was donated; it never touches the amount owed (`owed = totalSold - totalClaimed`). |
| ID-1 | `incorrect-equality` | `src/presale/PresaleClaim.sol:47` (`claim`, `amount == 0`) | Medium | False positive | `amount` comes from the user's own `vested - claimed` (`_claimable`), not from an external balance; nobody can force it to 0 or away from 0. The equality only returns `NothingToClaim`. |
| ID-2 | `uninitialized-local` | `src/PokToken.sol:29` (`constructor`, `total`) | Medium | False positive | In Solidity, local variables are 0 when declared; `total` is an accumulator that must start at 0 and is compared with `TOTAL_SUPPLY` at the end. |
| ID-3 | `uninitialized-local` | `src/presale/PresalePhases.sol:49` (`constructor`, `capSum`) | Medium | False positive | Same case: an accumulator of caps that starts at 0 and is compared with `maxSellingAmount_`. |
| ID-4 | `uninitialized-local` | `src/presale/PresalePricing.sol:28` (`_stableUsdValue`, `decimals`) | Medium | False positive | It is assigned in both valid branches (USDT and USDC); the third one reverts with `UnsupportedPaymentToken`. It is never used with the initial 0. |
| ID-5 | `uninitialized-local` | `src/presale/PresaleViews.sol:26` (`saleStatus`, `phasesOut`) | Medium | False positive | Fixed-size (3) memory array, created with zeros and fully filled in the loop that follows; `view` function. |
| ID-6 | `unused-return` | `src/presale/PresalePricing.sol:17-18` (`getEtherPrice`, `latestRoundData`) | Medium | False positive | Only `startedAt` is discarded. The other four values are validated: `price > 0`, `updatedAt != 0`, age ≤ 2 h and `answeredInRound >= roundId`. `startedAt` adds nothing to price freshness. Trust in the feed: accepted risk R13 (`docs/SECURITY.md`). |
| ID-7 | `timestamp` | `src/presale/PresaleConfig.sol:79` (`constructor`, `startingTime_ < block.timestamp`) | Low | Informational | Rejecting a start in the past requires reading the time; it only affects deployment. |
| ID-8 | `timestamp` | `src/presale/PresaleBuy.sol:48-49` (`_checkBuyer`, sale start and end) | Low | Informational | The purchase window is time-based by design. Since the Merge, the block proposer only chooses the slot (12 s) in which the transaction lands; at most it moves a purchase a few seconds earlier or later at the boundary, without gaining any cap or price that others could not get. |
| ID-9 | `timestamp` | `src/presale/PresaleViews.sol:67-68` (`_saleBlocker`) | Low | Informational | Quote view; same checks as ID-8, no writes. |
| ID-10 | `timestamp` | `src/presale/PresaleClaim.sol:44` (`claim`) | Low | Informational | Vesting is a function of time. A drift of a few seconds changes the vested amount by a tiny fraction, and what is not claimed remains available later: the total never exceeds what was purchased (`VestingMath.vested` ≤ `total`). |
| ID-11 | `timestamp` | `src/presale/PresalePhases.sol:99-100` (`_nextOpenPhase`) | Low | Informational | Each phase ends by date, a requirement of `docs/TOKENOMICS.md`. A purchase right at the boundary can fall into the next phase (higher price), and the buyer's protection is `minTokensOut`. Phase crossing and front-running: see the manual review (`manual-review.md`). |
| ID-12 | `timestamp` | `src/presale/PresaleConfig.sol:116` (`_requireSaleEnded`) | Low | Informational | `withdrawUnsold` only after `endingTime`; bringing it forward a few seconds does not allow withdrawing the amount owed. |
| ID-13 | `timestamp` | `src/presale/PresaleClaim.sol:82-83` (`_setClaimStart`) | Low | Informational | Bounds of the TGE chosen by the owner; accepted risk R6 (`docs/SECURITY.md`). |
| ID-14 | `timestamp` | `src/presale/PresaleClaim.sol:101` (`_claimable`) | Low | Informational | Same case as ID-10. |
| ID-15 | `timestamp` | `src/presale/PresalePricing.sol:20` (`getEtherPrice`, price age) | Low | Informational | The oracle freshness check requires comparing with the time; the 2 h margin makes a few seconds irrelevant. Accepted risk R13. |
| ID-16 | `low-level-calls` | `src/presale/PresaleBuy.sol:39` (`buyWithEther`, `call{value}`) | Informational | Informational | Needed to forward ETH without the 2,300 gas limit of `transfer`. The result is checked (`EthTransferFailed`), the effects are already written (`_processBuy`) and the function is `nonReentrant`. If the receiver reverts, ETH purchases are blocked: an assumption documented in `docs/SECURITY.md`, section 5 ("Funds receiver"). |
| ID-17 | `naming-convention` | `src/interfaces/IPresale.sol:222` (`PHASES_COUNT()`) | Informational | False positive | Getter of a public constant (`uint256 public constant PHASES_COUNT`); the Solidity style guide uses UPPER_CASE for constants, and the interface must declare the same name the compiler generates. |
| ID-18 | `naming-convention` | `src/interfaces/IPresale.sol:225` (`MAX_ORACLE_STALENESS()`) | Informational | False positive | Same reason as ID-17. |
| ID-19 | `naming-convention` | `src/interfaces/IPresaleClaim.sol:53` (`VESTING_DURATION()`) | Informational | False positive | Same reason as ID-17. |
| ID-20 | `naming-convention` | `src/interfaces/IPresaleClaim.sol:50` (`TGE_BPS()`) | Informational | False positive | Same reason as ID-17. |
| ID-21 | `naming-convention` | `src/interfaces/IPresaleClaim.sol:56` (`MAX_CLAIM_START_DELAY()`) | Informational | False positive | Same reason as ID-17. |

Table count: ID-0 to ID-21 = 22 rows; false positives ID-0 to ID-6 and ID-17 to ID-21 (12); informational ID-7 to ID-16 (10). It matches the summary of the original raw report (2 + 4 + 1 + 9 + 1 + 5 = 22).

## Findings

None of the Slither results is a finding: there is nothing to fix in `src/` as a result of this analysis. This does not mean that no problems exist: the manual review (`manual-review.md`) and the report (`docs/AUDIT.md`) are the ones that draw conclusions.

## What static analysis does not cover

- **Aderyn** was not run (retired tool, see `README.md`).
- Slither does not reason about the economics of the sale (phase crossing, rounding, per-wallet maximum), about nonce-based deployment, or about `VestingWallet` outside `src/`: these are left to the manual review.
- The cited lines correspond to the analyzed commit; if `src/` changes, the analysis must be run and triaged again.

## Appendix: changes after the audit (test stablecoins with a faucet)

This appendix does not modify the rows or counts above, which remain pinned to the audited commit. The test stablecoins ([Test stablecoins](../DESIGN_DECISIONS.md#test-stablecoins)) added `src/test-tokens/TestStable.sol` and `src/interfaces/ITestStable.sol` after the audit. Slither goes from 22 to 25 results, none of them high (the three new ones are triaged here).

| ID | Detector | Location | Slither sev. | Classification | Reason |
|---|---|---|---|---|---|
| ID-22 | `timestamp` | `src/test-tokens/TestStable.sol` (`faucet`) | Low | Informational | The faucet cooldown requires reading the time; a drift of a few seconds gives no advantage, and the cap can already be bypassed (R12). |
| ID-23 | `naming-convention` | `src/interfaces/ITestStable.sol` (`FAUCET_AMOUNT()`) | Informational | False positive | Getter of a public constant (`uint256 public constant FAUCET_AMOUNT`); the Solidity style guide uses UPPER_CASE for constants, and the interface must declare the same name the compiler generates (same reason as ID-17). |
| ID-24 | `naming-convention` | `src/interfaces/ITestStable.sol` (`FAUCET_COOLDOWN()`) | Informational | False positive | Same reason as ID-17 and ID-23. |

Count including the appendix: 25 results (0 findings, 14 false positives, 11 informational).

### Numbering in the current report

`slither-report.md` was regenerated on this repository and Slither numbers its 25 results differently. ID-0 to ID-15 are the same. The rest map as follows:

| ID in `slither-report.md` | Result | ID in this triage |
|---|---|---|
| ID-16 | `timestamp`, `TestStable.faucet` | ID-22 |
| ID-17 | `low-level-calls`, `buyWithEther` | ID-16 |
| ID-18 | `naming-convention`, `PHASES_COUNT()` | ID-17 |
| ID-19 | `naming-convention`, `FAUCET_AMOUNT()` | ID-23 |
| ID-20 | `naming-convention`, `MAX_ORACLE_STALENESS()` | ID-18 |
| ID-21 | `naming-convention`, `VESTING_DURATION()` | ID-19 |
| ID-22 | `naming-convention`, `TGE_BPS()` | ID-20 |
| ID-23 | `naming-convention`, `FAUCET_COOLDOWN()` | ID-24 |
| ID-24 | `naming-convention`, `MAX_CLAIM_START_DELAY()` | ID-21 |
