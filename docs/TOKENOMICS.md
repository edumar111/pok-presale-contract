# POK tokenomics

Date: 2026-12-19 · Single source of truth for the tokenomics decisions. The other documents link here instead of copying the numbers; the deployment parameters derived from them are in [DEPLOYMENT.md](DEPLOYMENT.md), "Parameters".

## Status of the decisions

| Decision | Value | Status |
|---|---|---|
| Supply | 100,000,000 POK, 18 decimals, no `mint` | Decided |
| Distribution | Option A (section 2) | Decided |
| Vesting schedule | Full proposal (section 3) | Decided |
| Phase prices | Scenario B (section 4) | Decided |
| Owner of the presale and treasury | One EOA | Decided |
| Airdrop | Separate project (phase 2); only its tokens are reserved here | Decided |
| Liquidity | L1: 20M to the EOA, not locked | Decided |
| Cap per phase | 10M each | Decided |
| Per-wallet limits | Minimum 10 USD, maximum 5,000 USD cumulative | Decided |
| Duration per phase | 30 days in the public Sepolia demo; 7 days by default in the script | Decided |

All decisions are closed (2026-12-19).

Everything runs on Sepolia, with test USDT/USDC. The USD figures are illustrative: they keep the tokenomics consistent, they are not meant to raise funds.

## 1. Principle

Whatever is not in a contract is only a promise. Each part of the supply has a custodian contract that enforces its rules; the only exception (liquidity) is declared as a limitation.

## 2. Distribution (option A)

| Part | % | POK | Custodian | What the code guarantees |
|---|---|---|---|---|
| Presale (3 phases) | 30% | 30,000,000 | `Presale` | Sells at most 30M at each phase's price. Purchased tokens only leave through `claim()` according to the vesting. The owner cannot withdraw the amount owed. |
| Treasury / ecosystem | 25% | 25,000,000 | `VestingWallet` (OZ) | Linear release over 24 months. |
| Liquidity | 20% | 20,000,000 | EOA | **Nothing.** Declared as accepted risk in `docs/SECURITY.md`. |
| Team | 15% | 15,000,000 | `TeamVesting` (on top of OZ `VestingWalletCliff`) | Nothing before the cliff; linear afterwards. |
| Community reserve | 10% | 10,000,000 | `VestingWallet` (OZ) used as a timelock | Locked for 6 months. See section 6. |

The reserve exists even though the airdrop is a later project: since there is no `mint`, whatever is not reserved at deployment cannot be created afterwards.

## 3. Release schedule

> Decided on 2026-12-23: buyer vesting goes from 180 to 90 days ([Buyer vesting](DESIGN_DECISIONS.md#buyer-vesting)). The `Presale` of the first Sepolia deployment (`deployments/history/sepolia-2026-12-21.json`) keeps 180 days; later deployments, including the current one (`deployments/sepolia.json`), use 90 days.

| Part | Rule | Parameters |
|---|---|---|
| Buyers | 20% at the TGE, the rest linear over 3 months, no cliff | `TGE_BPS = 2_000`, `VESTING_DURATION = 90 days` (constants; computed inside `Presale`). TGE: the owner sets it once between `endingTime` and `endingTime + 30 days`; if not set, it is automatic at `endingTime + 30 days` (`MAX_CLAIM_START_DELAY`, [Bounded and automatic TGE](DESIGN_DECISIONS.md#bounded-and-automatic-tge)) |
| Team | 12-month cliff, 36 months in total | Starts at the TGE, 365-day cliff, 1,095-day duration |
| Treasury | Linear over 24 months from the TGE | 730-day duration |
| Community reserve | Locked for 6 months, then free | Starts at TGE + 180 days, duration 0 |
| Liquidity | Free from the TGE | — |

TGE of the custodians: it is the `claimStart` that the deployment script sets with `setClaimStart(T)` at deployment, with `T` in `[endingTime, endingTime + 30 days]`; that same `T` is the start of the team and treasury schedules, and `T + 180 days` that of the reserve. From then on the owner can no longer move it ([One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)).

A detail of the OpenZeppelin cliff: the team vesting runs from the TGE, but nothing can be withdrawn until month 12. On that day 5M POK (12/36) are released at once, and the rest continues linearly.

Circulating supply, in millions of POK, assuming the presale sells out:

| Month | Buyers | Liquidity | Treasury | Team | Reserve | **Total** | % |
|---|---|---|---|---|---|---|---|
| 0 (TGE) | 6.0 | 20.0 | 0.0 | 0.0 | 0.0 | **26.0** | 26% |
| 3 | 30.0 | 20.0 | 3.1 | 0.0 | 0.0 | **53.1** | 53% |
| 6 | 30.0 | 20.0 | 6.3 | 0.0 | 10.0 | **66.3** | 66% |
| 12 | 30.0 | 20.0 | 12.5 | 5.0 | 10.0 | **77.5** | 78% |
| 24 | 30.0 | 20.0 | 25.0 | 10.0 | 10.0 | **95.0** | 95% |
| 36 | 30.0 | 20.0 | 25.0 | 15.0 | 10.0 | **100.0** | 100% |

## 4. Presale (scenario B)

`Phase.price` is expressed in USD with 6 decimals per token: 0.01 USD is written `10_000`.

| Phase | Cap | Price (USD) | `Phase.price` | Discount vs. phase 3 | Proceeds (USD) |
|---|---|---|---|---|---|
| 1 | 10M | 0.010 | `10_000` | 50% | 100,000 |
| 2 | 10M | 0.015 | `15_000` | 25% | 150,000 |
| 3 | 10M | 0.020 | `20_000` | — | 200,000 |
| **Total** | **30M** | average 0.015 | | | **450,000** |

- **FDV** (phase 3 price × 100M): 2,000,000 USD.
- **Market cap at the TGE** at a reference listing price of 0.025 USD (25% above phase 3), with 26M circulating: 650,000 USD. Multiple over the purchase price: ×2.50 in phase 1, ×1.67 in phase 2 and ×1.25 in phase 3.

What a buyer receives:

| Purchase | Phase 1 | Phase 2 | Phase 3 |
|---|---|---|---|
| 100 USD | 10,000 POK | 6,666.67 POK | 5,000 POK |
| 1,000 USD | 100,000 POK | 66,666.67 POK | 50,000 POK |
| 5,000 USD | 500,000 POK | 333,333.33 POK | 250,000 POK |

Phase rules:

- In the public Sepolia demo each phase lasts 30 days (90 in total). With the 90 days of vesting, everything purchased is vested 6 months after the start of the sale (with `TGE_DELAY = 0`, the default). The script's default is 7 days (21 in total). The first Sepolia deployment used 1-hour phases to test the full flow.
- Minimum purchase of 10 USD and maximum of 5,000 USD cumulative per wallet (500,000 POK in phase 1, 5% of the phase).
- A phase ends when it fills up or when its end date passes, whichever comes first.
- ETH purchases reject a Chainlink oracle price older than **2 hours** (`MAX_ORACLE_STALENESS`): twice the 1-hour update interval of the ETH/USD feed, to tolerate a late update without accepting old prices. Decided on 2026-12-19; the interval of the Sepolia feed was checked on 2026-12-20 in the fork test (`test/fork/PresaleFork.t.sol`): Chainlink publishes a heartbeat of 3600 s and the observed age of the latest answer was 2820 s.
- The unsold cap of a phase **does not roll over to the next one**. It stays unsold and the owner recovers it with `withdrawUnsold()` when the sale ends.
- The prices in the tests of the original prototype (0.005 / 0.05 / 0.50) only serve to exercise the logic: they multiply the price by 10 in each phase and are not publishable.

### Test stablecoins on Sepolia (not part of the POK tokenomics)

So that anyone trying the demo can pay, the deployment script creates two test tokens, tUSDT and tUSDC (6 decimals), with a public faucet. These values are parameters of the test tokens, not of the POK distribution or sale, and were set by the project author:

| Parameter | Value |
|---|---|
| Faucet payout | 5,000 units (`5_000e6`) per call and per address |
| Wait between calls | 24 hours per address and per token |
| Scope | Only the test tUSDT and tUSDC on Sepolia; the limit can be bypassed with several addresses |

The 5,000 payout matches the presale's per-wallet maximum. Contract and decision: [Test stablecoins](DESIGN_DECISIONS.md#test-stablecoins).

## 5. How the distribution is guaranteed

### Distribution in the token constructor

`PokToken` mints the 100M **directly to the custodians**, in the same transaction that creates it:

```solidity
uint256 public constant TOTAL_SUPPLY = 100_000_000 ether;

constructor(address[] memory recipients, uint256[] memory amounts)
    ERC20("POK", "POK")
    ERC20Permit("POK")
{
    if (recipients.length != amounts.length) revert LengthMismatch();
    uint256 total;
    for (uint256 i; i < recipients.length; ++i) {
        if (recipients[i] == address(0)) revert ZeroAddress();
        _mint(recipients[i], amounts[i]);
        total += amounts[i];
    }
    if (total != TOTAL_SUPPLY) revert InvalidSupply();
}
```

- **No wallet ever holds 100%.** The distribution is atomic: it either completes in full or the transaction reverts.
- **The distribution is recorded in the creation transaction**, verifiable on Etherscan against the table in section 2.

### Deployment order

The custodians must exist before the token, but `Presale` needs the token address. This is solved by **precomputing the address**: the script uses `vm.computeCreateAddress(deployer, nonce)` to compute where the token will land, first deploys the vesting wallets and the presale pointing at that address, and deploys the token last. The script checks that the final address matches the computed one.

After the token, the same script calls `presale.setClaimStart(T)` with the `T` it used as the start of the custodians (section 3, [One TGE for everyone](DESIGN_DECISIONS.md#one-tge-for-everyone)); doing it earlier would consume a nonce and break the precomputed address.

Rejected alternative: a factory contract (`PokLaunch`) that deploys everything in one transaction. It is more elegant, but adds a contract to test and audit.

Consequence for `Presale`: the `safeTransferFrom` in the constructor disappears (the token does not exist yet) and purchases revert if `pok.balanceOf(presale) < maxSellingAmount`.

### Tests that verify it

1. Each custodian holds exactly its amount, and the sum is 100M.
2. The deployer only holds the liquidity part (20M); nothing else.
3. The constructor reverts with mismatched lengths, a zero address or a sum other than 100M.
4. The actual token address matches the precomputed one.
5. The reserve releases nothing before 6 months; after `transferOwnership(airdrop)`, `release()` sends everything to the airdrop and nothing to the EOA.

## 6. Community reserve: who manages it

In OpenZeppelin v5, `VestingWallet` is `Ownable`: its owner is the beneficiary, and `release()` is public and always sends to the owner.

| Moment | Who controls it |
|---|---|
| Months 0 to 6 | Nobody: locked by code, not even the EOA can move it. |
| Phase 2 (before month 6) | The EOA transfers ownership of the wallet to the airdrop contract. From then on, anyone can call `release()` and the 10M go straight to the airdrop, without passing through the EOA. |
| If phase 2 does not happen | When the lock expires, the EOA can claim them. Their destination would have to be decided (for example, moving them to the treasury with their own vesting). |

Declared risk: if the handover happens after month 6, the EOA could claim the 10M for itself. That is why the handover must take place before the lock expires.

## 7. Decisions closed on 2026-12-19 (defaults accepted)

| Decision | Chosen | Reason | Rejected |
|---|---|---|---|
| Liquidity | **L1:** 20M to the EOA, not locked, declared as a limitation | Zero extra code | L2 (Uniswap pool on Sepolia with locked LP tokens): becomes a phase 2 candidate |
| Caps | **Equal:** 10M per phase, 450,000 USD maximum proceeds | Simple; matches the prototype's tests | Increasing (5/10/15M, 500,000 USD) and decreasing (15/10/5M, 400,000 USD) |
| Per-wallet limits | **Minimum 10 USD, maximum 5,000 USD** cumulative | One wallet cannot exceed 5% of phase 1 | 50,000 USD (half of phase 1), 10,000 USD (10%), 1,000 USD (1%) |
| Duration per phase | **30 days** (90 in total) in the public demo; 7 days by default in the script | The demo is shared on social media: 3 months to buy and another 3 until everything purchased is vested | 7 days (21 in total), 60 days (180 in total) |

## Appendix: alternatives considered

**Distribution.**

| Part | A (chosen) | B: minimal | C: sale-oriented |
|---|---|---|---|
| Presale | 30% | 40% | 50% |
| Liquidity | 20% | 20% | 25% |
| Treasury | 25% | 25% | 15% |
| Team | 15% | 15% | 10% |
| Community reserve | 10% | — | — |
| Circulating at the TGE | 26% | 28% | 35% |

B was rejected because a later airdrop would have to come out of the treasury and would change the already published tokenomics. C, because 35% circulating from day one is not very realistic.

**Prices** (10M caps):

| Scenario | Phase 1 | Phase 2 | Phase 3 | Proceeds (USD) | FDV (USD) |
|---|---|---|---|---|---|
| A. Conservative | 0.005 | 0.0075 | 0.010 | 225,000 | 1,000,000 |
| **B. Medium (chosen)** | 0.010 | 0.015 | 0.020 | 450,000 | 2,000,000 |
| C. High | 0.050 | 0.075 | 0.100 | 2,250,000 | 10,000,000 |
| D. Gentle curve | 0.016 | 0.018 | 0.020 | 540,000 | 2,000,000 |

A, B and C have the same shape (50% and 25% discounts) and differ only in scale. D rewards early buyers less.

**Vesting.** The simpler alternatives (everything at the TGE for buyers, team linear over 24 months with no cliff, treasury and reserve unlocked) were rejected: buyer vesting is the part that demonstrates the most technically.
