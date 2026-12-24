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
| PokToken | [`0xaC4b8dCd299CBACE87474C3f5Cc8DEDA4f2981f6`](https://sepolia.etherscan.io/address/0xaC4b8dCd299CBACE87474C3f5Cc8DEDA4f2981f6#code) |
| Presale | [`0xCf5f499900610571ddf391F9E051936A1562ABb6`](https://sepolia.etherscan.io/address/0xCf5f499900610571ddf391F9E051936A1562ABb6#code) |
| TeamVesting (team) | [`0xAA6d0312cC00655D9a2c46A3f71E462A19F1682B`](https://sepolia.etherscan.io/address/0xAA6d0312cC00655D9a2c46A3f71E462A19F1682B#code) |
| VestingWallet (treasury) | [`0x4031EB95CC116df2972836b1B1583E57450cbab6`](https://sepolia.etherscan.io/address/0x4031EB95CC116df2972836b1B1583E57450cbab6#code) |
| VestingWallet (reserve) | [`0x6A19C322A7f75c9a7853877EF5329C088f27A673`](https://sepolia.etherscan.io/address/0x6A19C322A7f75c9a7853877EF5329C088f27A673#code) |
| TestStable tUSDT | [`0x4fF79d562AbB241C9453a38878d55f077796fD31`](https://sepolia.etherscan.io/address/0x4fF79d562AbB241C9453a38878d55f077796fD31#code) |
| TestStable tUSDC | [`0x0b8C0953464fE47537B9c9789DEE91DefF2c95aD`](https://sepolia.etherscan.io/address/0x0b8C0953464fE47537B9c9789DEE91DefF2c95aD#code) |

Deployer and owner: `0x5A685864f789f24d81a8a98D3629B1FaeD820cdB`. Deployment block: 12399211.

Schedule (UTC), fixed in the contracts:

| Milestone | Date |
|---|---|
| Sale opens (phase 1) | 2026-12-23 23:23:12 |
| Phase 1 ends, by time | 2027-01-22 23:23:12 |
| Phase 2 ends, by time | 2027-02-21 23:23:12 |
| Sale ends and TGE (claims open) | 2027-03-23 23:23:12 |
| Buyer vesting ends (90 days) | 2027-06-21 23:23:12 |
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
