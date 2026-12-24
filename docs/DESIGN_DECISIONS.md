# Design decisions

The decisions that shape the contracts: what was chosen, why, what was rejected and what it costs. They describe the current code. How it all fits together is in [ARCHITECTURE.md](ARCHITECTURE.md), and the figures are in [TOKENOMICS.md](TOKENOMICS.md).

## Atomic distribution

**Decision.** `PokToken` receives recipients and amounts in its constructor, mints straight to each custodian and reverts unless the sum is exactly 100M. `Presale` needs the token address before the token exists, so the script precomputes it from the deployer's nonce and checks it at the end. Purchases revert until the presale holds its full allocation.

**Why.** Minting everything to one account and distributing it later leaves a wallet with 100% of the supply, and a distribution that depends on a script finishing.

**Rejected.** A factory contract (one more contract to audit for little benefit); an `initialize` function in the presale (an intermediate state and a privileged function).

**Cost.** The deployment is nonce-sensitive: the account cannot send anything else between the computation and the token deployment. The 20M of liquidity go to an EOA, the only part without a custodian contract.

## Token without owner

**Decision.** `PokToken` is `ERC20` plus `ERC20Permit` with a fixed supply. No owner, `mint`, privileged `burn`, pause, blacklist or fees.

**Why.** The tokenomics is expressed as percentages of 100M; an owner who can mint could change that total. The control the project needs lives in `Presale`.

**Rejected.** A capped `mint` (no later issuance justifies it); an owner who renounces after deployment (requires trusting that it happens); a pausable token (it could freeze buyers).

**Cost.** A mistake in the distribution cannot be fixed, only redeployed.

## Modular presale

**Decision.** `Presale` is a single deployed contract assembled from `abstract` modules. Each one owns its part of the storage, and pure calculations live in the `PresaleMath` and `VestingMath` libraries. Interfaces hold the external surface, the errors and the NatSpec.

**Why.** Configuration, phases, pricing, limits, purchase, claim and administration in one file are hard to review. With one owner per variable, it is clear which code can change it.

**Rejected.** A linear inheritance chain (each module would depend on all the previous ones); running the whole allocation loop in the library (it meant copying every phase to memory).

**Cost.** More files, and an inheritance order that matters: `PresaleConfig` must be constructed before `PresalePhases`.

## Buyer vesting

**Decision.** `Presale` computes the vesting itself: 20% at the TGE and the rest linear over 90 days, without a cliff. It stores two amounts per buyer, `purchased` and `claimed`. The percentage and the duration are constants.

**Why.** There may be hundreds of buyers: one `VestingWallet` each would mean a deployment per purchase. Constants remove a way to misconfigure the deployment. The first Sepolia deployment used 180 days; it was shortened to 90 so that a sale of 90 days plus vesting fits in six months.

**Rejected.** A separate vesting contract for several beneficiaries (it moves tokens between contracts and duplicates the accounting); vesting parameters in the constructor.

**Cost.** Sold tokens stay in `Presale` until they are claimed, so `balance >= totalSold - totalClaimed` must always hold. These properties are tested; the numbering is the one used in the claim and vesting fuzz tests, separate from the system-wide invariants in [ARCHITECTURE.md](ARCHITECTURE.md#9-tests-and-ci):

| | Claim property |
|---|---|
| I1 | A buyer never claims more than they purchased |
| I2 | The sums of `claimed` and `purchased` match `totalClaimed` and `totalSold` |
| I3 | The vested amount never decreases with time or with the total, so `claimable` cannot underflow |
| I4 | Before the effective TGE, `claimable` is 0 and `claim` reverts |
| I5 | Exactly at the TGE, 20% is claimable, rounded down |
| I6 | Once vesting ends, the claims add up to exactly what was purchased |
| I7 | The POK balance covers what is owed |
| I8 | The effective TGE never changes after someone was able to claim |
| I9 | `setClaimStart` succeeds only once and only within its bounds |

## Bounded and automatic TGE

**Decision.** The owner sets the TGE (`claimStart`) once, between the end of the sale and 30 days later, and never in the past. If they never do, it is automatic at `endingTime + 30 days`.

**Why.** The owner needs some room to choose the date, but must not be able to withhold purchased tokens indefinitely.

**Rejected.** Accepting a past date: it would change a schedule already in force.

**Cost.** The owner can still delay the TGE by up to 30 days. It is documented as a centralization risk.

## One TGE for everyone

**Decision.** The deployment script picks a single `T`, uses it as the start of the team and treasury vesting (and `T + 180 days` for the reserve), and calls `setClaimStart(T)` in the same deployment. `TeamVesting` only makes OpenZeppelin's `VestingWalletCliff` concrete.

**Why.** The start of a `VestingWallet` is immutable and is set before the sale. Without a rule, the team could start vesting up to 30 days before or after the buyers.

**Rejected.** Always starting the custodians at the earliest or at the latest possible TGE: in both cases the dates can diverge.

**Cost.** The TGE cannot be moved after deployment, not even if the sale sells out early. No contract checks that the dates match: it depends on the script. The vesting wallets inherit single-step, renounceable ownership from OpenZeppelin.

## Limits on owner powers

**Decision.** The sale token only leaves through `claim` or `withdrawUnsold`, which works after the sale and only for what exceeds the amount owed. `emergencyERC20Withdraw` rejects POK. The pause and the blacklist only affect purchases, never `claim`.

**Why.** Whoever has paid must be able to collect without depending on the owner. Letting the owner withdraw unsold tokens during the sale would also let them stop it halfway.

**Rejected.** A blacklist that confiscates balances; pausing claims; allowing POK in the emergency withdrawal, even bounded.

**Cost.** POK sent to the presale by mistake can only be recovered after the sale, and only by the owner.

## Per-wallet limits

**Decision.** A minimum of 10 USD per purchase and a cumulative maximum of 5,000 USD per wallet, both measured in USD with 18 decimals. The full amount paid counts, including the dust that buys no tokens.

**Why.** Measuring in USD gives every phase and every payment method the same limit. With 18 decimals, ETH purchases lose no precision.

**Rejected.** 6-decimal limits; exempting the last purchase from the minimum (one more branch to recover less than 500 POK).

**Cost.** The maximum can be bypassed with several wallets. At the end of phase 3, up to 500 POK may remain that nobody can buy; `withdrawUnsold` recovers them.

## Quotes and views

**Decision.** Quotes and purchases use the same `view` calculation, and the purchase then writes the result. If the sale state blocks the purchase, the quote returns a status instead of reverting. It does revert with an unsupported token or without a valid price.

**Why.** Two implementations of the allocation could diverge. A client also needs to show a paused or finished sale without treating it as an error.

**Rejected.** A separate quote function that replicates the loop; views that revert with the purchase error.

**Cost.** About 600 more gas per purchase when it was introduced. Quotes ignore the per-wallet limits and the blacklist, because they do not receive the buyer.

## Packed storage

**Decision.** Each phase takes one slot (`uint96` cap and sold, `uint32` price and end time) and so does each buyer (`uint128` purchased and claimed). The ABI stays in `uint256`. Stablecoin decimals are read once, in the constructor.

**Why.** A purchase used to read four cold slots per phase. Measured savings are in [GAS.md](GAS.md).

**Rejected.** Narrow types in the ABI (they break clients and save nothing); putting the USD contributed into the buyer's slot (it was estimated to save more, but merges the storage of two modules and forces a cap on the limit).

**Cost.** The constructor must reject values that do not fit, with their own errors, and writes use `SafeCast`. The project values are far below the maximums: the largest cap is almost 8,000 times smaller than a `uint96`, and `uint32` timestamps last until 2106.

## Custom errors

**Decision.** Custom errors without a contract prefix (`SoldOut`, not `Presale__SoldOut`), with parameters where they help explain the cause.

**Why.** A client decodes each error with the ABI of the contract it calls, so the origin is already known.

**Rejected.** A prefix in every contract, or only in `Presale`, which would leave two conventions.

**Cost.** Two contracts can declare the same error (`ZeroAddress`) and share its selector.

## Compiler settings

**Decision.** `via_ir = true` with 200 optimizer runs.

**Why.** It saves 1.52% on average across purchases and claims, makes no scenario worse and reduces the bytecode of `Presale`.

**Rejected.** 10,000 runs with `via_ir`: 0.26 points more, in exchange for 1,965 more bytes.

**Cost.** Slower builds. Etherscan verification needs exactly the same settings. In tests, `block.timestamp` may be reused after `vm.warp`; use `vm.getBlockTimestamp()`.

## Test stablecoins

**Decision.** `TestStable` (tUSDT and tUSDC) can only be issued through a public faucet: 5,000 units per address every 24 hours. No owner and no open `mint`. `HelperConfig` deploys them before the script reads the nonce.

**Why.** Anyone must be able to try the demo, without depending on third-party faucets and without deploying test code with an open `mint`.

**Rejected.** `MockERC20` with an open `mint`; a separate faucet contract with an owner.

**Cost.** The faucet limit can be bypassed with several wallets, which is acceptable on testnet.
