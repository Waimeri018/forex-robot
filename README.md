# Profit Pilot V16

`ProfitPilotV16.mq5` is an MT5 Expert Advisor using closed-bar EMA/RSI/ATR signals, optional higher-timeframe confirmation, position sizing, and risk filters.

## Install and build

1. Copy `ProfitPilotV16.mq5` into the terminal's `MQL5/Experts` folder.
2. Open it in MetaEditor and compile with **F7**.
3. Resolve any broker-specific symbol or execution restrictions before enabling algorithmic trading.

This repository environment does not include MetaEditor or the MetaTrader compiler, so compilation and terminal execution have not been verified here.

## Protection and reversal behavior

- Every new market entry is submitted with a server-side stop-loss. Optional fixed take-profit, break-even locking, and trailing protection are applied to that position.
- When enabled, an SL exit queues an opposite market entry after the configured cooldown. The reversal waits for the symbol to be flat, trading conditions to pass, and daily/equity risk limits to permit entries. This avoids using an opposite pending order whose result differs between netting and hedging accounts.
- The EA manages at most one position for its symbol and magic number at a time.
- Daily starting equity and peak equity are persisted in MT5 terminal global variables, keyed by account login and magic number; queued reversals are stored per symbol. Risk limits use account equity.
- Daily-loss and drawdown limits halt new entries and queued reversals; they do not forcibly close an existing position, which remains protected by its server-side stop-loss.
- A non-EA position on the same symbol blocks new entries in netting mode.

## Validation before live use

Compile in MetaEditor, run MT5 Strategy Tester checks for both netting and hedging account modes (where supported), and forward-test on a demo account with the intended broker/symbol. Confirm stop-distance rules, lot sizing, slippage, commissions, session time, and reversal behavior. This EA is not certified for live trading; its risk limits and protective orders do not eliminate trading risk.

## Lovable dashboard

The repository also contains a Lovable-compatible React/Vite dashboard.

```bash
npm install
npm run dev
```

Production build:

```bash
npm run build
```

To connect this repository in Lovable:

1. Open Lovable and choose **New project** -> **Import from GitHub**.
2. Select `Waimeri018/forex-robot`.
3. Lovable will use the root `package.json` and deploy the Vite app.
4. Push changes to the `main` branch to update the GitHub source; Lovable should show the revision and rebuild according to that project's GitHub sync settings.

The dashboard polls `/ea-status.json` every five seconds. The default file is a clearly labeled preview and contains no simulated financial account or trade. MT5 status integration requires a secure bridge or an authorized backend endpoint that writes `public/ea-status.json` or provides the equivalent JSON API. It must not expose broker credentials or write trade commands from the browser.
