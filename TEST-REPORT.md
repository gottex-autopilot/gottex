# Test report — Gottex phase 1

Run 2026-12-14, Foundry 1.9.0, solc 0.8.26, optimizer 200 runs, cancun.

## Offline suite: 28 passed, 0 failed

- `GottexOrders.t.sol` — 13 unit tests: escrow on create, DCA execution
  (owner receives stock, keeper receives exactly 30 bps), not-due revert,
  completion with exact dust refund, limit fill at/below limit, limit
  unmet revert, stale-feed revert (27h), fresh-feed execution after a
  64h weekend gap, slippage guard revert on 2x pool drift with budget
  intact, cancel refunds full remainder, expired order cannot execute
  but can cancel, create validation (asset/amount/interval/slippage/
  limit/expiry), overdue order does not burst.
- `GottexAttack.t.sol` — 10 attack tests: stranger cannot cancel,
  executor cannot redirect output (stock to owner, only fixed incentive
  to executor), reentrant router blocked on execute and cancel,
  fee-on-transfer deposit reverts on balance-delta check, double cancel
  reverts, executing a closed order reverts, negative and zero feed
  prices revert, no admin surface (owner/pause/sweep selectors absent).
- `GottexFuzz.t.sol` — 3 fuzz tests, 256 runs each: conservation
  (escrowed = spent + incentives + dust refund, contract ends empty),
  slippage bound (fills only within oracle-minus-bound, otherwise
  reverts with budget intact), cancel always refunds the full budget
  at any time including after expiry.
- `Fork.t.sol` — 2 tests, no-op without `GOTTEX_FORK_RPC`.

## Fork suite (live Robinhood Chain mainnet): 2 passed

`GOTTEX_FORK_RPC=https://rpc.mainnet.chain.robinhood.com forge test --match-contract Fork`

- All seven canonical stock tokens answer `symbol()` and 18 decimals;
  USDG answers 6 decimals.
- All seven Chainlink feeds answer 8 decimals with positive answers;
  SwapRouter02 `factory()` returns the official Uniswap V3 factory
  `0x1f7d7550B1b028f7571E69A784071F0205FD2EfA`.

## Contract size

`GottexOrders` runtime 6,025 bytes (limit 24,576).

## Not proven

- No live swap has been executed through the real router/pool; fork
  tests verify addresses and interfaces, not a fill.
- Unaudited. Mock router/feed behavior is an approximation of Uniswap
  V3 and Chainlink.
