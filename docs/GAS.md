# Gas: baseline and optimizations

The baseline was measured **before optimizing**; the optimizations were then applied one by one, each with its own measurement. The baseline is kept below exactly as measured; the "Before/After" tables compare it with the final state. Summary: the one-slot phase, the one-slot buyer position, the immutable stablecoin decimals and `via_ir` were accepted; the allocation cache and the `unchecked` blocks were rejected because they save less than 1%.

## Measured environment

| Item | Value |
|---|---|
| Measured baseline | `src/` before any optimization. The benchmarks (`test/unit/GasBenchmark.t.sol`), `.gas-snapshot` and `snapshots/baseline.json` were added right after it |
| Measured final state | `src/` with rows 1 to 4 and `via_ir`, that is, the current layout |
| forge | 1.10.1 (`7c15a1dd`) |
| solc | 0.8.24, `evm_version = "cancun"` |
| Optimizer (baseline) | enabled, `optimizer_runs = 200`, without `via_ir` |
| Optimizer (final) | enabled, `optimizer_runs = 200`, **with `via_ir`** (see "Optimizer comparison") |

## What each figure measures

There are three sources; they are not interchangeable:

1. **Call gas per scenario** (`snapshots/baseline.json`, versioned). Written by `GasBenchmark.t.sol` with `vm.snapshotGasLastFrame` right after the call. It is the gas of the function's frame, without the previous state or the test's assertions. It is the reference figure for comparing optimizations.
2. **Gas report** (`forge test --gas-report`): call gas as shown in the trace (`-vvvv`), aggregated (min/mean/median/max) over all the unit tests that invoke it.
3. **`.gas-snapshot`**: gas of the **whole test** (setup, `vm.warp`, `vm.prank`, assertions and call). It is not the cost of a function; it only serves to detect regressions of the whole with `forge snapshot --check`.

Relationship between 1 and 2, verified: in the 8 scenarios the trace (`-vvvv`) shows exactly 2800 gas more than the frame (e.g. `claim` at the TGE: 110752 in the trace and 107952 in the frame). The cheatcode's documentation says it measures "from the perspective of the callee"; the exact cause of the 2800 was not verified.

## Reproducibility

```
forge snapshot --match-path 'test/unit/*' --no-match-test 'testFuzz'          # regenerate .gas-snapshot
forge snapshot --check --match-path 'test/unit/*' --no-match-test 'testFuzz'  # check
forge test --match-path 'test/unit/GasBenchmark.t.sol'                          # regenerate snapshots/baseline.json
git diff --exit-code snapshots/baseline.json                                    # check that it did not change
```

Why these filters:
- `forge snapshot --check` **without filters fails**: `test/fork/*` needs `SEPOLIA_RPC_URL` and network access, and the fuzz and invariant tests report `runs/μ/~` values that vary with the seed and are not in the snapshot.
- No seed was pinned in `foundry.toml`: the unit tests use no randomness. The only fuzzing in `test/unit` (`testFuzz_*` in `Phases.t.sol`) is excluded by name.
- `vm.snapshotGasLastFrame` writes `snapshots/baseline.json` (the file is named after the group). It is versioned. Two runs were confirmed to give the same file.
- **`forge coverage` overwrites `snapshots/baseline.json` with instrumented gas** (e.g. the first `buyWithEther` goes from 157754 to 164912). After measuring coverage it must be regenerated with `forge test --match-path 'test/unit/GasBenchmark.t.sol'` before committing. CI checks it with `git diff --exit-code snapshots/baseline.json` before the coverage step.

If a change raises gas on purpose, both files are regenerated and the commit explains it. CI (`.github/workflows/ci.yml`, job `Contracts`, step "No gas regression") runs `forge snapshot --check --tolerance 2 --match-path 'test/unit/*' --no-match-test 'testFuzz'`, with the same filters.

## Baseline per function

### Call gas per scenario (`snapshots/baseline.json`)

Base scenario: 50 USDT (6 decimals) in phase 1, or 0.1 ETH with ETH = USD 2,000; real limits (min. USD 10, max. USD 5,000). The "Trace" column is the frame plus 2800 (the `-vvvv` value, comparable with the gas report).

| Scenario | Frame (reference) | Trace |
|---|---|---|
| `buyWithStable`, buyer's first purchase | 174352 | 177152 |
| `buyWithStable`, subsequent purchase | 88852 | 91652 |
| `buyWithStable`, purchase crossing from phase 1 to 2 (no per-wallet limits) | 140319 | 143119 |
| `buyWithEther`, first purchase | 181823 | 184623 |
| `buyWithEther`, subsequent purchase | 88423 | 91223 |
| `claim`, at the TGE (first claim) | 107952 | 110752 |
| `claim`, partial (30 days after the TGE, second claim) | 56652 | 59452 |
| `claim`, final (everything vested, second claim after the TGE) | 56198 | 58998 |

Scenario **added during the optimization work** (it was not in the original baseline): `buyWithStable`, a buyer's first purchase with the phase already started (another buyer already bought in that phase). It was added so as not to attribute to the packing the cost of the first write of `sold` (from zero to nonzero, paid by the first purchase of each phase). Its baseline was measured with `src/` untouched, before the first optimization, and is 123052 (frame) in the table below. There is no figure for it in the original baseline; the other eight did not change when it was added.

| Added scenario | Frame (baseline, `src/` untouched) | Trace |
|---|---|---|
| `buyWithStable`, buyer's first purchase with the phase already started | 123052 | 125852 |

Each test checks with assertions, outside the measured call, that the scenario is what it claims to be (accumulated purchases, phases before and after the crossing, partial or full claim).

### Before / After table

"Before" is the baseline (scenario frames, `src/` untouched, `optimizer_runs = 200` without `via_ir`). "After" is the final state (all accepted optimizations, `via_ir` enabled). In parentheses, the aggregated gas report (trace) of `forge test --gas-report --match-path 'test/unit/*' --no-match-test testFuzz`, which mixes all the scenarios of the unit tests (the minimums of ~29,000 are calls that revert early); the number of calls changed (baseline: 31, 198 and 59; final: 31, 220 and 64) because tests were added. The frame figures are those of `snapshots/baseline.json`, copied as is.

| Function | Before | After | Savings | Change applied |
|---|---|---|---|---|
| `buyWithStable` | first 174352, first with phase started 123052, subsequent 88852, phase crossing 140319 (report: min 29493, mean 130216, median 177116, max 259044) | first 149321, first with phase started 115121, subsequent 80921, phase crossing 108476 (report: min 30026, mean 113627, median 152109, max 186198) | 25031 (14.36%), 7931 (6.45%), 7931 (8.93%), 31843 (22.69%) | One-slot phase; one-slot position (costs 216 gas per purchase); immutable decimals; `via_ir` |
| `buyWithEther` | first 181823, subsequent 88423 (report: min 28861, mean 114214, median 116223, max 184719) | first 157754, subsequent 81454 (report: min 28913, mean 102059, median 109254, max 160650) | 24069 (13.24%), 6969 (7.88%) | One-slot phase; one-slot position; `via_ir` |
| `claim` | TGE 107952, partial 56652, final 56198 (report: min 28720, mean 81572, median 93652, max 110752) | TGE 88274, partial 54074, final 53802 (report: min 28795, mean 70890, median 82388, max 91074) | 19678 (18.23%), 2578 (4.55%), 2396 (4.26%) | One-slot position; `via_ir` |
| `PokToken` deployment | 1067148 gas | 973536 gas | 93612 (8.77%) | `via_ir` |
| `Presale` deployment | 2589024 gas | 2170830 gas | 418194 (16.15%) | One-slot phase and position, immutable decimals, `via_ir` (the constructor now calls `decimals()` on both stablecoins) |
| `TeamVesting` deployment | 639642 gas | 577209 gas | 62433 (9.76%) | `via_ir` |

The deployment costs come from the gas report (deployment in the tests, with the tests' constructor arguments).

### Accepted optimizations, one row per change

Each change was measured on its own, on top of the previous one, with `forge test --match-path 'test/unit/GasBenchmark.t.sol'` (frame, `snapshots/baseline.json`) and `optimizer_runs = 200` without `via_ir`, except the last row. Format: before, after, savings (percentage of "before"). Negative savings are a cost.

**1. Two-slot phase** (intermediate step, to measure each layout; not the final layout). `Phase[3]` goes from 4 slots per phase to `PhaseData { uint128 cap; uint128 sold; uint64 price; uint64 endTime }`.

| Scenario | Before | After | Savings |
|---|---|---|---|
| `buyWithStable` first | 174352 | 153695 | 20657 (11.85%) |
| `buyWithStable` first, phase started | 123052 | 119495 | 3557 (2.89%) |
| `buyWithStable` subsequent | 88852 | 85295 | 3557 (4.00%) |
| `buyWithStable` phase crossing | 140319 | 116105 | 24214 (17.26%) |
| `buyWithEther` first | 181823 | 161166 | 20657 (11.36%) |
| `buyWithEther` subsequent | 88423 | 84866 | 3557 (4.02%) |
| `claim` (TGE, partial, final) | 107952, 56652, 56198 | unchanged | 0 |

**2. One-slot phase (accepted; replaces the two-slot one).** `PhaseData { uint96 cap; uint96 sold; uint32 price; uint32 endTime }`. Additional savings over the two-slot layout, which is what decides (threshold: 1% more in the user functions):

| Scenario | 2 slots | 1 slot | Additional savings |
|---|---|---|---|
| `buyWithStable` first | 153695 | 151586 | 2109 (1.37%) |
| `buyWithStable` first, phase started | 119495 | 117386 | 2109 (1.76%) |
| `buyWithStable` subsequent | 85295 | 83186 | 2109 (2.47%) |
| `buyWithStable` phase crossing | 116105 | 111887 | 4218 (3.63%) |
| `buyWithEther` first | 161166 | 159057 | 2109 (1.31%) |
| `buyWithEther` subsequent | 84866 | 82757 | 2109 (2.49%) |

Rows 1 and 2 combined against the baseline: `buyWithStable` first 174352 to 151586 (13.06%), with phase started 123052 to 117386 (4.60%), subsequent 88852 to 83186 (6.38%), crossing 140319 to 111887 (20.26%); `buyWithEther` first 181823 to 159057 (12.52%), subsequent 88423 to 82757 (6.41%). The one-slot layout stays. Cost: the maximum price goes from 2^64−1 to 2^32−1 (USD 4,294.97 per token; the highest in the project is USD 0.02), and five unit tests and one fuzz test that forced `AmountTooSmall` with a price of 1e19 now use the maximum price and an 18-decimal stablecoin (see [Packed storage](DESIGN_DECISIONS.md#packed-storage)).

**3. One-slot buyer position.** `Position { uint128 purchased; uint128 claimed }` in a single mapping, with `SafeCast.toUint128` on writes.

| Scenario | Before | After | Savings |
|---|---|---|---|
| `claim` TGE | 107952 | 89048 | 18904 (17.51%) |
| `claim` partial | 56652 | 54848 | 1804 (3.18%) |
| `claim` final | 56198 | 54394 | 1804 (3.21%) |
| `buyWithStable` (all scenarios) and `buyWithEther` | e.g. subsequent 83186 / 82757 | 83402 / 82973 | -216 (-0.26%) on each purchase |

Purchases already wrote `purchased` to a slot of its own, so they save nothing and pay for the `SafeCast` (216 gas). It is accepted: the claim saves between 3% and 17%, and the cost on the purchase is 0.14% to 0.26%. It is the only accepted optimization that raises the gas of any user function.

**4. Stablecoin decimals as immutables.** `decimals()` is read once in the constructor, with the check for more than 18 decimals (`UnsupportedDecimals`) moved there.

| Scenario | Before | After | Savings |
|---|---|---|---|
| `buyWithStable` first | 151802 | 151105 | 697 (0.46%) |
| `buyWithStable` first, phase started | 117602 | 116905 | 697 (0.59%) |
| `buyWithStable` subsequent | 83402 | 82705 | 697 (0.84%) |
| `buyWithStable` phase crossing | 112103 | 111406 | 697 (0.62%) |
| `buyWithEther`, `claim` | unchanged | unchanged | 0 |

**Accepted even though it saves less than 1%.** The rule rejects a change that saves less than 1% **and** reduces readability or security. This one reduces neither: it removes an external call to a third-party contract from every purchase, and the behavior change (the constructor requires the stablecoins to exist and to have 18 decimals or fewer) was part of the approved design. If a strict reading of the rule is preferred, it can be reverted along with the two decimals tests; the exception is recorded in [Compiler settings](DESIGN_DECISIONS.md#compiler-settings).

**5. `via_ir`** (with `optimizer_runs = 200`; see the full comparison below). "Before" is the state after rows 1 to 4.

| Scenario | Before | After | Savings |
|---|---|---|---|
| `buyWithStable` first | 151105 | 149321 | 1784 (1.18%) |
| `buyWithStable` first, phase started | 116905 | 115121 | 1784 (1.53%) |
| `buyWithStable` subsequent | 82705 | 80921 | 1784 (2.16%) |
| `buyWithStable` phase crossing | 111406 | 108476 | 2930 (2.63%) |
| `buyWithEther` first | 159273 | 157754 | 1519 (0.95%) |
| `buyWithEther` subsequent | 82973 | 81454 | 1519 (1.83%) |
| `claim` TGE | 89048 | 88274 | 774 (0.87%) |
| `claim` partial | 54848 | 54074 | 774 (1.41%) |
| `claim` final | 54394 | 53802 | 592 (1.09%) |

Cumulative total of the five rows against the baseline: see the Before / After table above.

### Contract sizes (`forge build --sizes`)

| Contract | Runtime (B), baseline | Runtime (B), final `src/` with `runs = 200` without `via_ir` | Runtime (B), final with `via_ir` (chosen configuration) | Initcode (B), baseline | Initcode (B), final | Gas report deployment size (B), baseline | Gas report deployment size (B), final |
|---|---|---|---|---|---|---|---|
| `PokToken` | 3631 | 3631 | 3218 | 5795 | 5160 | 6243 | 5608 |
| `Presale` | 10424 | 10981 | 9108 | 12539 | 11166 | 13243 | 11870 |
| `TeamVesting` | 2565 | 2565 | 2297 | 3153 | 2666 | 3217 | 2730 |

The `Presale` runtime grows by 557 B with the `src/` changes (the explicit views, `SafeCast`, the decimals reads in the constructor) and then shrinks by 1873 B with `via_ir`; all of them are far from the 24,576 B limit. The last column is what the gas report shows and is larger than the initcode; the reason was not verified (probably the constructor arguments, unconfirmed).

At the time of these measurements there was no other deployable contract in `src/` (the rest were `abstract` modules, interfaces and `internal` libraries), and `script/` was empty: there were no deployment scripts to measure.

## Optimizations tried and rejected

All measured on top of the state after rows 1 to 4 of the accepted ones (frame, `optimizer_runs = 200` without `via_ir`). Rule: a change is rejected if it saves less than 1% in the user functions and reduces readability or security. All were reverted (the repository's code does not contain them).

**Allocation cache.** The allocation logic is split into `_previewAllocation` / `_nextOpenPhase` / `_applyAllocation`. It was tried in two steps.

| Step | Change | Before → After (`buyWithStable` subsequent) | Maximum savings across scenarios |
|---|---|---|---|
| a | `_nextOpenPhase` copies each phase once to memory (one `SLOAD` per phase) and `_previewAllocation` reuses that copy | 82705 → 82517 | 188 gas (0.12% to 0.23%); 375 (0.34%) on phase crossing |
| b | in addition, `_processBuy` returns the final phase and avoids rereading `currentPhase` for the event | 82517 → 82449 | 68 more gas (0.05% to 0.09%) |
| a + b | | 82705 → 82449 | 256 gas (0.17% to 0.31%); 443 (0.40%) on crossing; `buyWithEther` 258 (0.16% to 0.31%) |

Reason: with the phase in one slot, each reread of a field of the same phase is a warm `SLOAD` (100 gas), so the cache saves little. It adds a function and a return value in exchange for less than 0.4%. Rejected.

**Justified `unchecked`.** It was tried in five places, each with a comment citing its prior check: `cap - sold` and the two phase index increments in `PresalePhases`, plus the time subtraction in `PresaleClaim` and `remaining - cost` in `PresaleMath`. Excluded by design: `VestingMath`, `PresaleViews`, the oracle and `claimed +=`.

| Group | Before → After | Savings per scenario |
|---|---|---|
| `PresalePhases` (3 places) | `buyWithStable` subsequent 82705 → 82491; crossing 111406 → 110920 | 214 gas (0.13% to 0.26%); 486 (0.44%) on crossing; claim unchanged |
| All (5 places) | subsequent 82705 → 82491; crossing 111406 → 110835 | purchases 214 gas (0.13% to 0.26%), crossing 571 (0.51%); `claim` 52 gas (0.06% to 0.10%) |

Reason: less than 1% in all user functions, and each block leaves an invariant that must be maintained by hand whenever the neighboring code changes (less safe than the default `checked` arithmetic). Rejected. `totalSold +=` and the `for` loop counters were not tried: with the five places above the total savings do not reach 1%, and these two would add on the order of a few hundred gas at most (not measured).

**`optimizer_runs = 10,000` without `via_ir`.** Saves 0.50% on average and increases the `Presale` runtime to 13,511 B; it does not reach 1% (table in the optimizer comparison).

## Optimizer comparison

Four configurations on the final `src/` (rows 1 to 4 applied), with `forge test --match-path 'test/unit/GasBenchmark.t.sol'` and the variables `FOUNDRY_OPTIMIZER_RUNS` and `FOUNDRY_VIA_IR` (with `FOUNDRY_OUT` and `FOUNDRY_CACHE_PATH` in a temporary directory so as not to mix builds). Criteria to win: average savings of at least 1% in the `buy*` and `claim` scenarios; no scenario gets worse by more than 1%; `Presale` runtime below 24,576 B; `forge coverage` still works. Reference: `runs = 200` without `via_ir` (the baseline configuration).

| Scenario (frame) | 200, without `via_ir` | 10,000, without `via_ir` | 200, with `via_ir` | 10,000, with `via_ir` |
|---|---|---|---|---|
| `buyWithStable` first | 151105 | 150545 (-0.37%) | 149321 (-1.18%) | 149030 (-1.37%) |
| `buyWithStable` first, phase started | 116905 | 116345 (-0.48%) | 115121 (-1.53%) | 114830 (-1.77%) |
| `buyWithStable` subsequent | 82705 | 82145 (-0.68%) | 80921 (-2.16%) | 80630 (-2.51%) |
| `buyWithStable` phase crossing | 111406 | 110705 (-0.63%) | 108476 (-2.63%) | 108132 (-2.94%) |
| `buyWithEther` first | 159273 | 158850 (-0.27%) | 157754 (-0.95%) | 157522 (-1.10%) |
| `buyWithEther` subsequent | 82973 | 82550 (-0.51%) | 81454 (-1.83%) | 81222 (-2.11%) |
| `claim` TGE | 89048 | 88725 (-0.36%) | 88274 (-0.87%) | 88089 (-1.08%) |
| `claim` partial | 54848 | 54525 (-0.59%) | 54074 (-1.41%) | 53889 (-1.75%) |
| `claim` final | 54394 | 54071 (-0.59%) | 53802 (-1.09%) | 53617 (-1.43%) |
| **Average of the 9 scenarios** | | **-0.50%** | **-1.52%** | **-1.78%** |
| Scenario with the smallest savings | | -0.27% | -0.87% | -1.08% |
| `Presale` runtime (B) | 10981 | 13511 | 9108 | 11073 |
| `Presale` initcode (B) | 13597 | 16127 | 11166 | 13131 |
| `Presale` deployment cost (gas report) | not measured | not measured | 2170830 | not measured |

No scenario gets worse in any configuration (all changes are savings). Result:

- `runs = 10,000` without `via_ir`: **does not win** (0.50% on average, less than 1%) and the bytecode grows by 23%.
- `runs = 200` with `via_ir`: **wins** (1.52% on average, runtime 9108 B, smaller bytecode than the reference). `forge coverage` works (lcov report generated with `FOUNDRY_VIA_IR=true`; all contracts in `src/` at 100% of lines and branches) and the full suite passes.
- `runs = 10,000` with `via_ir`: also meets the criteria (1.78% on average, runtime 11,073 B); `forge coverage` was not checked with this configuration.

**Chosen: `optimizer_runs = 200` with `via_ir = true`** (`foundry.toml`; [Compiler settings](DESIGN_DECISIONS.md#compiler-settings)). Two scenarios are individually below 1% (`buyWithEther` first, 0.95%; `claim` at the TGE, 0.87%); it is accepted on the average, as an exception to the 1% per function rule. `runs = 10,000` with `via_ir` would save 0.26 points more on average (from 1.52% to 1.78%) in exchange for 1965 B more of runtime; for a presale that is used only a few times, it is not worth it. This is measured and decided only with this repository's benchmarks; it promises nothing for other code.

Side effects of `via_ir` to be aware of:
- Full compilation takes longer (`forge build` from scratch: about 60 s on the machine used).
- `block.timestamp` can be reused after `vm.warp` within the same test function. One test (`PokToken.t.sol`, `test_RevertWhen_PermitExpired`) failed because of this and now reads `vm.getBlockTimestamp()`. The other tests pass unchanged.

## Candidates not applied

These were left out by decision of the project owner on the packed-storage design. **They were not measured**, so no savings figure is given here.

| Candidate | Reason for not applying it |
|---|---|
| Put `usdContributed` into `Position` (buyer in one slot with three fields, `uint88 purchased; uint88 claimed; uint80 usdContributed`) | It merges the storage of `PresaleLimits` and `PresaleClaim`, which have different owners ([Modular presale](DESIGN_DECISIONS.md#modular-presale)), and forces `maxPerWalletUsd` to be bounded to 2^80−1, which breaks the "no limits" setting (`type(uint256).max`) of the tests. |
| Pack `totalSold` with `currentPhase` | Decision of the project owner: outside the scope of the optimization work. The recorded reason was that it merges the storage of two modules ([Modular presale](DESIGN_DECISIONS.md#modular-presale)); in the current code both variables belong to `PresalePhases`, so that part of the reason does not hold and only the scope one remains. |
| Pack `totalClaimed` with `claimStart` | Same: outside the scope; both variables now belong to `PresaleClaim`, so the two-module reason does not hold either. |

## Custom errors versus the prototype

**Conclusion: a function-against-function comparison is not clean; what was measured is the cost of a revert.**

Why it is not comparable (the `Presale.sol` of the original prototype, not included in this repository, versus `src/Presale.sol`): the prototype has no vesting (the claim delivers everything when the sale ends), no per-wallet limits, no `minTokensOut`, no pause and no TGE calculation; the current contract also adds new modules and checks. Any total difference would mix those changes with the change from `require` with a string to a custom error. That is why no "savings" are published for `buyWithStable`, `claim` or bytecode.

Method (outside the repository, without touching the prototype): a temporary Foundry project with the same `solc 0.8.24`, `cancun` and `optimizer_runs = 200`, and a minimal contract with the same condition written as `require(cond, "string")` and as `if (!cond) revert Error()`. The strings are those of the prototype. Gas of the reverting call, with the address already warm:

| Case | `require` with string | Custom error | Difference |
|---|---|---|---|
| `"Sold out"` / `SoldOut()` | 22329 | 22280 | 49 |
| `"Nothing to claim"` / `NothingToClaim()` | 22347 | 22258 | 89 |
| `"Presale not started yet"` / `PresaleNotStarted(uint256,uint256)` (with 2 parameters) | 22389 | 22312 | 77 |
| Successful path of the same check | 5297 | 5289 | 8 |

Reading: the savings per revert are 49 to 89 gas. That is less than 0.4% **of the cost of the revert itself** (which includes the base cost of the call, about 22,000 gas); it is not a percentage of a purchase or a claim. On the successful path it is about 8 gas. The real benefit of custom errors is decoding them with parameters in the dApp ([Custom errors](DESIGN_DECISIONS.md#custom-errors)), not gas. The effect on bytecode size was not measured in isolation.

The full-function figures of the prototype are not published: since it is a different contract, comparing them with the table above would mix logic changes. Its runtime size (6374 B) is not comparable with that of `Presale` (10424 B) for the same reason.
