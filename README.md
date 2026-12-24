# POK Presale Contracts

[![CI](https://github.com/edumar111/pok-presale-contract/actions/workflows/ci.yml/badge.svg)](https://github.com/edumar111/pok-presale-contract/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Solidity contracts of **POK**, a fixed-supply ERC-20 with a three-phase presale, on-chain vesting and a distribution enforced by code. Built with Foundry and OpenZeppelin v5.

**Live dApp:** <https://presale.linkventas.com> (Sepolia)

> [!WARNING]
> **Testnet only.** This is a portfolio project on **Sepolia**. POK has no economic value, it is not a financial product, and no real money is involved.
>
> **No third-party audit.** The contracts have only been through a self-audit. It does not certify that the code is safe, nor does it replace an independent review. See [docs/AUDIT.md](docs/AUDIT.md) and [docs/SECURITY.md](docs/SECURITY.md).

## What it does

- **`PokToken`**: 100M fixed supply, minted in the constructor straight to its custodians. No owner, no `mint`.
- **`Presale`**: three price phases, payment in USDT, USDC or ETH (Chainlink), per-wallet limits, and claim with vesting (20% at the TGE, the rest linear over 90 days). The owner can neither withdraw what buyers are owed nor block their claims.
- **Vesting** for the team (cliff), treasury and community reserve with OpenZeppelin contracts.
- **`TestStable`**: test stablecoins with a public faucet, only for the demo.

```mermaid
flowchart LR
    T[PokToken<br/>100M] -->|30M| P[Presale]
    T -->|25M| TR[Treasury<br/>VestingWallet]
    T -->|20M| L[Liquidity<br/>EOA]
    T -->|15M| TV[TeamVesting]
    T -->|10M| RE[Reserve<br/>VestingWallet]
    S[tUSDT / tUSDC / ETH] -->|payment| P
    C[Chainlink ETH/USD] -->|price| P
    P -->|claim with vesting| B[Buyers]
```

`Presale` is one contract assembled from small modules, each owning its part of the state. The token address is computed before it is deployed, so the whole supply is distributed in a single transaction. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Quality

| | |
|---|---|
| Tests | Unit, fuzz (1,000 runs), invariant (256 runs × 50 calls), integration and Sepolia fork |
| Coverage | CI requires ≥ 95% of lines and branches per contract |
| Gas | Snapshot checked in CI; measurements in [docs/GAS.md](docs/GAS.md) |
| Static analysis | Slither in CI, with every result triaged in [docs/audit/findings-triage.md](docs/audit/findings-triage.md) |
| Symbolic checks | halmos on the vesting formula, with its limits stated in the report |

## Getting started

You need [Foundry](https://getfoundry.sh) (CI uses v1.10.1).

```bash
git clone --recurse-submodules https://github.com/edumar111/pok-presale-contract.git
cd pok-presale-contract
forge build
forge test
```

No environment variables are needed. The fork test is skipped unless `SEPOLIA_RPC_URL` is set (see `.env.example`).

```bash
forge fmt --check
forge snapshot --check --tolerance 2 --match-path 'test/unit/*' --no-match-test 'testFuzz'
forge coverage --report lcov --no-match-coverage '^(test|script)/' --no-match-path 'test/fork/*'
python3 .github/scripts/coverage.py lcov.info 95
git restore snapshots/baseline.json   # forge coverage rewrites it with instrumented gas
```

To deploy on a local Anvil node and go through purchase, TGE and claim, follow the [local walkthrough](docs/DEPLOYMENT.md#local-walkthrough-on-anvil). Deploying on Sepolia is described in the same document.

## Sepolia deployment

<!-- deployment:start -->
Contracts verified on Etherscan. Full data (hashes, blocks, schedule and smoke test) in [`deployments/sepolia.json`](deployments/sepolia.json); earlier deployments in [`deployments/history/`](deployments/history/).

| Contract | Address |
|---|---|
| PokToken | [`0x969d6c4CD80Ed4DcE694372723fd57304bD61e1b`](https://sepolia.etherscan.io/address/0x969d6c4CD80Ed4DcE694372723fd57304bD61e1b#code) |
| Presale | [`0x33FffCF16EaA62898BF53e5875B3D6DDcA1627bB`](https://sepolia.etherscan.io/address/0x33FffCF16EaA62898BF53e5875B3D6DDcA1627bB#code) |
| TeamVesting (team) | [`0xecb58165F19D9C6845eF1137A2B3b6d799815954`](https://sepolia.etherscan.io/address/0xecb58165F19D9C6845eF1137A2B3b6d799815954#code) |
| VestingWallet (treasury) | [`0x1429e194B9B5a13E905Cef2BbC190e67bd5cD0c9`](https://sepolia.etherscan.io/address/0x1429e194B9B5a13E905Cef2BbC190e67bd5cD0c9#code) |
| VestingWallet (reserve) | [`0xf876dB40645ABe163980556902A865F708Abd5eE`](https://sepolia.etherscan.io/address/0xf876dB40645ABe163980556902A865F708Abd5eE#code) |
| TestStable tUSDT | [`0x4E94b81B9E2f38D32fe01807a652a886B70ec530`](https://sepolia.etherscan.io/address/0x4E94b81B9E2f38D32fe01807a652a886B70ec530#code) |
| TestStable tUSDC | [`0xa2664C5A650F1cF5776b27DF4c31036EA1060Fa7`](https://sepolia.etherscan.io/address/0xa2664C5A650F1cF5776b27DF4c31036EA1060Fa7#code) |

Deployer and owner: `0x5A685864f789f24d81a8a98D3629B1FaeD820cdB`. Deployment block: 12404884.

Schedule (UTC), fixed in the contracts:

| Milestone | Date |
|---|---|
| Sale opens (phase 1) | 2026-12-24 19:35:48 |
| Phase 1 ends, by time | 2027-01-23 19:35:48 |
| Phase 2 ends, by time | 2027-02-22 19:35:48 |
| Sale ends and TGE (claims open) | 2027-03-24 19:35:48 |
| Buyer vesting ends (90 days) | 2027-06-22 19:35:48 |
<!-- deployment:end -->

## Documentation

| Document | Contents |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Contracts, units, flows and invariants |
| [docs/TOKENOMICS.md](docs/TOKENOMICS.md) | Distribution, vesting, prices and limits |
| [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) | Deployment order, parameters and rules |
| [docs/SECURITY.md](docs/SECURITY.md) | Threat model and accepted risks |
| [docs/AUDIT.md](docs/AUDIT.md) | Self-audit |
| [docs/GAS.md](docs/GAS.md) | Gas measurements |
| [docs/DESIGN_DECISIONS.md](docs/DESIGN_DECISIONS.md) | Design decisions, rejected alternatives and their cost |

## License

[MIT](LICENSE)
