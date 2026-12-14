<p align="center">
  <img src="brand/gottex-logo-official.jpg" alt="Gottex" width="160">
</p>

<h1 align="center">Gottex</h1>

<p align="center">Set the course. Gottex buys the stocks.</p>

Gottex is a stock autopilot on Robinhood Chain (chain 4663). Escrow USDG
once; Gottex buys canonical Robinhood stock tokens for you on a schedule
(DCA) or when the price reaches your target (limit order), through the
existing Uniswap V3 pools, guarded by the official Chainlink feeds.

**Status: phase 1 — contracts and tests. Not deployed. Unaudited.**
Escrowed budgets sit in the contract while orders are open; read
[design.md](design.md) for the custody risk and every limit, stated
plainly.

## How it works

- **DCA** — fixed USDG amount every interval (minimum 1 hour) until the
  budget is spent.
- **Limit** — one purchase when the Chainlink price is at or below your
  limit.
- **Execution is permissionless.** Anyone can execute a due order and
  earns a fixed 30 bps incentive from the order budget. Stock tokens go
  directly to the order owner, never to the executor.
- **Cancel any time.** The owner withdraws the remaining budget in one
  call. No owner, no pause, no upgrade, no sweep — there is no admin
  path to user funds.
- **Oracle guard.** The minimum acceptable fill is derived from the
  Chainlink price minus your slippage bound. If the pool has drifted
  beyond it, execution reverts and the order stays open.
- **Fresh feeds only.** Equity feeds go quiet over the weekend;
  execution requires a feed no older than 26 hours, so orders never
  fill on a weekend-stale price.

## Assets

Only the seven canonical stock tokens are accepted, fixed immutably at
deploy (same-name impostors exist — check addresses):

| Asset | Token | Chainlink feed |
|---|---|---|
| NVDA | `0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC` | `0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15` |
| AAPL | `0xaF3D76f1834A1d425780943C99Ea8A608f8a93f9` | `0x6B22A786bAa607d76728168703a39Ea9C99f2cD0` |
| MSFT | `0xe93237C50D904957Cf27E7B1133b510C669c2e74` | `0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E` |
| AMZN | `0x12f190a9f9d7d37a250758b26824b97ce941bf54` | `0xD5a1508ceD74c084eBf3cBe853e2C968fB2a651C` |
| GOOGL | `0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3` | `0xF6f373a037c30F0e5010d854385cA89185AE638b` |
| META | `0xc0D6457C16Cc70d6790Dd43521C899C87ce02f35` | `0x7C38C00C30BEe9378381E7B6135d7283356D71b1` |
| TSLA | `0x322F0929c4625eD5bAd873c95208D54E1c003b2d` | `0x4A1166a659A55625345e9515b32adECea5547C38` |

USDG `0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168` (6 decimals).
Uniswap V3 SwapRouter02 `0xCaf681a66D020601342297493863E78C959E5cb2`.

Stock tokens are tokenized debt securities issued by Robinhood Assets
(Jersey) Limited, not shares, and may not be offered to US persons.

## Tests

28 tests: unit, attack, and fuzz (256 runs each), plus 2 opt-in fork
tests against Robinhood Chain mainnet. See [TEST-REPORT.md](TEST-REPORT.md).

```sh
forge test
GOTTEX_FORK_RPC=https://rpc.mainnet.chain.robinhood.com forge test --match-contract Fork
```

## License

MIT — see [LICENSE](LICENSE).
