# Static analysis

> Part of a **self-audit**, not a third-party audit. Sepolia-only project, no real money. A tool returning no results does not mean the code is secure.

> **Later change (2026-12-23).** Buyer vesting went from 180 to 90 days (`PresaleClaim.VESTING_DURATION`, [Buyer vesting](../DESIGN_DECISIONS.md#buyer-vesting)). This document describes the code reviewed at the time, with 180 days, and is not rewritten. The change came later and is not part of the commit given below.

- **Analyzed commit:** `508001670d6a2741c3ebf2616b4b6b1583b5c67b` of the private development repository
- **Date:** 2026-12-20
- **Scope:** `src/` (1,388 lines in 17 files). Out of scope: `lib/`, `test/`, `script/`, the dApp (separate, private repository) and the original prototype (not included in this repository).
- **Build:** Foundry 1.10.1, Solidity 0.8.24, EVM `cancun`, optimizer at 200 runs, `via_ir = true` (`foundry.toml`).

## Contents

| File | What it is |
|---|---|
| `slither-report.md` | Raw Slither report in list format (`--checklist`). The original run gave 22 results, `ID-0` to `ID-21`; for this repository, see "Re-run on this repository". |
| `slither-output.txt` | Human-readable output of the same run, grouped by detector. |
| `findings-triage.md` | Triage of each result: finding, false positive with its reason, or informational. |
| `code-review.md` | Code review: security checklist per contract, targeted attacks, attempts to break the invariants, halmos and findings. |

There is no Aderyn report: see section 3.

Final self-audit report: [`docs/AUDIT.md`](../AUDIT.md).

## Re-run on this repository

On 2026-12-24 both tools were run again on the `src/` of this repository, with the same versions:

- **Slither 0.11.6:** 25 results (7 medium, 10 low, 8 informational, 0 high); `slither . --fail-high` exits with 0. The report is identical to the one obtained from the development repository on the same day. Compared with the original run there are three more results, all from the test stablecoin added after the audit; they are triaged in the appendix of `findings-triage.md`, together with the new numbering.
- **halmos 0.3.3:** `2 passed; 0 failed` (`VestingMathHalmosTest`).

`slither-report.md` and `slither-output.txt` are the output of this run. The rest of this document describes the original one.

## 1. Slither

| Tool | Version |
|---|---|
| `slither-analyzer` | **0.11.6** |
| `crytic-compile` | 0.4.2 (dependency installed by `pip`) |
| Local Python | 3.14 (macOS arm64); 3.12 in CI |

### Installation
In a virtual environment outside git (`.venv-audit/` is in `.gitignore`), with no global packages:

```bash
python3 -m venv .venv-audit
.venv-audit/bin/pip install slither-analyzer==0.11.6
.venv-audit/bin/slither --version   # 0.11.6
```

`solc-select` is not needed: Slither compiles with `forge` (Foundry) and reads its artifacts.

### Configuration (`slither.config.json`)

| Key | Value | Why |
|---|---|---|
| `filter_paths` | `(lib/\|test/\|script/)` | Only `src/` is reported; OpenZeppelin, tests, mocks and scripts are out of scope. |
| `exclude_dependencies` | `true` | Does not report contracts in `lib/`, even when they are inherited. |
| `compile_force_framework` | `foundry` | Forces compilation with `forge` (honors `via_ir` and the remappings). |
| `foundry_compile_all` | `false` | `crytic-compile` adds `--skip ./test/** ./script/**`: it does not compile what is not analyzed. |

**No detector is excluded** (`detectors_to_exclude` is not set) and there is no `// slither-disable` in `src/`. All 102 detectors of this version run.

### Running it
From the repository root:

```bash
# raw report (the exit code is 255 because there are results: this is expected)
.venv-audit/bin/slither . --checklist --show-ignored-findings > docs/audit/slither-report.md 2> docs/audit/slither-output.txt
# same command as CI: only fails on high severity
.venv-audit/bin/slither . --fail-high
```

- Slither first runs `forge clean` and `forge build --build-info --force`: it deletes `out/` and `cache/` and recompiles everything.
- The first 3 lines of `slither-report.md` (`'forge clean' running …`) were removed, because they only contain the absolute path of the local machine, and the links were prefixed with `../../` so that they work from this folder. The rest is the unedited output.
- `via_ir = true` causes no problems: compilation finishes without errors and 51 contracts (those in `src/` and their dependencies) are analyzed with 102 detectors.

### Result
22 results: 0 high severity, 7 medium, 9 low and 6 informational according to Slither. None of them is a finding: see `findings-triage.md`.

Exit codes checked locally on the analyzed commit:

| Command | Code |
|---|---|
| `slither . --fail-high` | **0** |
| `slither . --fail-medium` | 255 (the 7 medium results are false positives, see `findings-triage.md`) |

## 2. CI

After the coverage threshold, the `contracts` job in `.github/workflows/ci.yml` installs Python 3.12 (`actions/setup-python` pinned by SHA, v7.1.0), installs `slither-analyzer==0.11.6` with `pip` and runs `slither . --fail-high`. It uses the same `slither.config.json`. CI only runs for `main` (pushes and pull requests), so at the time of the analysis the step had not yet run there; only the command and its exit code had been checked locally.

## 3. Aderyn: out of scope

Cyfrin **retired Aderyn on November 13, 2026**. The notes of the last release (`aderyn-v0.6.8`, 2026-01-22) say:

> Aderyn retired — release downloads withdrawn on November 13, 2026. […] Official binaries, updater binaries, npm archives, Homebrew formula assets, and distribution manifests have been withdrawn. Historical shell-installer URLs print a retirement notice and exit with status 1. Source archives, tags, checksums, and release history are retained for reference.

What was tried (2026-12-20, macOS arm64):

| Route | Result |
|---|---|
| Binary from release `aderyn-v0.6.8` (`aderyn-aarch64-apple-darwin.tar.xz`) | The URL answers `Not Found` (9 bytes are downloaded; their SHA-256 does not match the published `624c6652bb94…5a27d4aac`). Releases 0.6.4 to 0.6.8 only keep the `.sha256` files. |
| Homebrew (`brew tap cyfrin/tap`) | The `aderyn` 0.6.8 formula points to the same withdrawn URL. The `tap` was undone. |
| npm (`@cyfrin/aderyn`) | `E404 Not Found`; the `aderyn` npm package is a 0.0.1 placeholder. |
| crates.io (`cargo install aderyn`) | The highest published version is 0.0.0: there is no installable package. |

The only remaining route, building the `aderyn-v0.6.8` tag from source with Rust, was ruled out: the tool is retired and unmaintained, and anyone cloning the repository could not reproduce the result.

**Decision (2026-12-20):** Aderyn is left out of the static analysis, which relies on Slither alone. The code review must cover Aderyn's own detectors more carefully (centralization, misplaced `nonReentrant`, ETH sent to arbitrary addresses, `ecrecover`, `push0`, etc.), and the absence of Aderyn must be stated in the limitations of `docs/AUDIT.md`.
