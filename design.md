# Gottex — design

Stock autopilot on Robinhood Chain (chain 4663). A user escrows USDG once;
Gottex buys canonical Robinhood stock tokens for them on a schedule (DCA)
or when the price reaches their target (limit order), through the existing
Uniswap V3 pools, guarded by the official Chainlink feeds.

Status: **phase 1 — contracts and tests only. Not deployed. Unaudited.**
No token is described in this repository, and none is needed for the
product to work.

## Verified facts (checked on-chain 2026-12-14)

- USDG `0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168`, 6 decimals.
- Canonical stock tokens (18 decimals, ERC-8056 `uiMultiplier`):
  NVDA `0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC`,
  AAPL `0xaF3D76f1834A1d425780943C99Ea8A608f8a93f9`,
  MSFT `0xe93237C50D904957Cf27E7B1133b510C669c2e74`,
  AMZN `0x12f190a9f9d7d37a250758b26824b97ce941bf54`,
  GOOGL `0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3`,
  META `0xc0D6457C16Cc70d6790Dd43521C899C87ce02f35`,
  TSLA `0x322F0929c4625eD5bAd873c95208D54E1c003b2d`.
  Same-name impostor tokens exist; only these addresses are accepted,
  fixed immutably at deploy.
- Uniswap V3 on 4663: factory `0x1f7d7550B1b028f7571E69A784071F0205FD2EfA`,
  SwapRouter02 `0xCaf681a66D020601342297493863E78C959E5cb2`
  (`router.factory()` verified on-chain). USDG/NVDA pools exist at fee
  tiers 100/500/3000/10000; the 500 tier is the main pool.
- Chainlink feeds (8 decimals, price of ONE token, multiplier already
  included — never re-apply `uiMultiplier`), from the canonical Chainlink
  directory for Robinhood mainnet:
  NVDA `0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15`,
  AAPL `0x6B22A786bAa607d76728168703a39Ea9C99f2cD0`,
  MSFT `0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E`,
  AMZN `0xD5a1508ceD74c084eBf3cBe853e2C968fB2a651C`,
  GOOGL `0xF6f373a037c30F0e5010d854385cA89185AE638b`,
  META `0x7C38C00C30BEe9378381E7B6135d7283356D71b1`,
  TSLA `0x4A1166a659A55625345e9515b32adECea5547C38`.
  Re-read the directory before deploy; feed addresses can rotate.

## How it works

One contract, `GottexOrders`. No owner, no pause, no upgrade, no sweep.
The asset list, USDG, and router are immutable constructor parameters.
Adaptation means deploying a new version; users migrate voluntarily.

1. **Create.** The user escrows a USDG budget for one order:
   - DCA: fixed USDG amount every `interval` seconds until the budget
     is spent;
   - Limit: one purchase when the Chainlink price is at or below the
     user's limit price.
   The user sets `maxSlippageBps` (their worst acceptable execution
   price versus the oracle) and an expiry.
2. **Execute.** Anyone may call `execute(orderId)`. The contract checks
   the order is due, the feed is fresh, and (for limit orders) the
   oracle price meets the limit. It computes the minimum acceptable
   output from the oracle price and the user's slippage bound, swaps
   USDG → stock token through SwapRouter02 with that `amountOutMinimum`,
   and sends the stock tokens **directly to the user**, never to the
   executor. The executor earns a small incentive (30 bps of the
   executed amount, in USDG, taken from the order budget) so keepers
   have a reason to run orders on time.
3. **Cancel.** The owner can cancel at any time and withdraw the
   remaining budget in the same call. Nobody else can touch it. There
   is no admin path to user funds.

## Safety design

- **Escrow custody risk, stated plainly:** while an order is open, its
  USDG budget sits in the contract. That is the minimum custody DCA
  requires. Mitigations: cancel-and-withdraw is always available to the
  owner, the contract has no owner/pause/upgrade/sweep, deposits are
  verified by balance delta (fee-on-transfer or non-standard tokens
  revert), and accounting is per-order with a conservation invariant
  under fuzz test. The contract is **unaudited**; users should escrow
  only what they can afford to lose to a bug.
- **Feed staleness:** the equity feeds update 24/5 with the US market
  (0.5% deviation, 24h heartbeat) and go quiet over the weekend.
  Execution requires `block.timestamp - updatedAt <= 26 hours`, so
  orders cannot execute on a weekend-stale price, while a calm weekday
  (no 0.5% move) still executes. Limit orders additionally require the
  oracle price itself to meet the limit.
- **Pool-vs-oracle guard:** `amountOutMinimum` is derived from the
  oracle price minus the user's slippage bound. If the pool price has
  drifted or been manipulated beyond that bound, the swap reverts and
  the order stays open. The executor cannot force a bad fill.
- **Executor cannot steal:** output goes to the order owner; the
  incentive is fixed by the contract, not chosen by the executor;
  reentrancy is locked; state is updated before external calls.
- **Schedule integrity:** DCA `nextExec` advances by exactly one
  interval per execution, so a late keeper cannot burst-spend the
  budget; missed slots execute one at a time, each still guarded.

## Limits and open risks

- Unaudited, deployed nowhere. Mainnet use needs an external audit and
  explicit approval.
- Orders only execute while the feed is fresh — in practice, US market
  days. A DCA slot falling on a weekend executes on the next fresh
  feed, not at the weekend pool price. This is deliberate.
- Pool liquidity is real but finite (USDG/NVDA main pool ~$1.6M);
  large orders will move the price and may revert on the slippage
  guard instead of filling. That is the guard working.
- Stock tokens are tokenized debt securities issued by Robinhood
  Assets (Jersey) Limited, not shares; issuer/custody risk is inherited
  in full. They may not be offered to US persons.
- Feed or router addresses rotating after deploy cannot be patched
  (no admin); a new version would be deployed instead.
- The executor incentive is paid from the user's budget; total cost per
  execution is incentive + pool fee + price impact, all bounded by the
  user's slippage setting versus the oracle.

## Phase plan

1. Contracts + tests + public repo (this phase).
2. Website with live prices and a working order simulator.
3. Deploy; product usable.
4. Only then, any token decision — product first, never the reverse.
