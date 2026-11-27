# Profit Pilot V16 + MT5 Telemetry Dashboard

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

The repository also contains a Lovable-compatible React/Vite dashboard and an authenticated, read-only telemetry bridge. The browser never receives the MT5 ingest token. Dashboard status requires a server-side password login and a short-lived bearer session held only in page memory; refresh requires signing in again. There are no trading-control endpoints.

```bash
npm install
npm test
```

### Run the bridge and dashboard locally

1. Copy `.env.example` to `.env`.
2. Set `MT5_INGEST_TOKEN` and `SESSION_SECRET` to different random values of at least 32 characters (for example, generate each with `openssl rand -hex 32`). Set a private `DASHBOARD_PASSWORD` of at least 12 characters.
3. Keep the local value `ALLOWED_ORIGIN=http://localhost:5173`.
4. In one terminal run `npm run bridge`; in another run `npm run dev`.
5. In the EA inputs set `InpBridgeURL` to `http://127.0.0.1:8787/api/mt5/status` and `InpBridgeToken` to the same value as `MT5_INGEST_TOKEN`.
6. In MetaTrader, add `http://127.0.0.1:8787` to **Tools → Options → Expert Advisors → Allow WebRequest for listed URL**. Open the dashboard at `http://localhost:5173` and sign in with `DASHBOARD_PASSWORD`.

The loopback URL works only when MT5 and the bridge run on the same machine. For a terminal on another computer or Lovable-hosted dashboard, deploy the bridge at a public HTTPS origin and use that URL instead.

The local sample binds only to loopback, and the EA permits plain HTTP only for its loopback development URL. For a live terminal or hosted dashboard, deploy the bridge behind HTTPS and configure:

- `MT5_INGEST_TOKEN`: private random shared secret; enter the same value in the EA inputs.
- `DASHBOARD_PASSWORD`: private dashboard login password.
- `SESSION_SECRET`: a different private random secret, at least 32 characters.
- `ALLOWED_ORIGIN`: exact dashboard origin(s), comma-separated if needed (scheme + host, no path), e.g. the Lovable preview and published domains.
- `HOST=0.0.0.0` if required by the hosting platform; local default is `127.0.0.1`.
- Serve the bridge over HTTPS in production; the bridge does not terminate TLS itself.
- `STATUS_STALE_MS=20000` (or another suitable stale threshold).

On Lovable, set the build variable `VITE_BRIDGE_API_URL` to `https://your-bridge-host.example/api`, then rebuild/redeploy the frontend. Set the MT5 EA URL to `https://your-bridge-host.example/api/mt5/status`, allow the bridge origin in MetaTrader WebRequest settings, and use the exact same ingest token on both sides. Do not put the ingest token or dashboard password in Lovable frontend variables, source files, screenshots, or shared `.set` files. Use environment-variable secret storage at the bridge host.

The bridge keeps the latest snapshot and recent state changes in memory; run one bridge instance for a dashboard/terminal pair. MT5 sends a status-only snapshot every five seconds. The browser polls the authenticated status endpoint every five seconds and clearly marks telemetry stale after the configured threshold. No MT5 login, broker password, or order command is sent to or accepted by the bridge.

### Recommended Render setup

The repository includes `render.yaml` for a free Render web service. Publish the Lovable app first so you have its exact HTTPS origin, then:

1. In Render, create a **Blueprint** from this GitHub repository and approve the `profit-pilot-mt5-bridge` service.
2. Set the prompted `DASHBOARD_PASSWORD` and `ALLOWED_ORIGIN` values. Use your Lovable origin (or comma-separated preview and published origins). Render generates `MT5_INGEST_TOKEN` and `SESSION_SECRET` privately.
3. After the service is healthy, use its `https://…onrender.com` address in `VITE_BRIDGE_API_URL` (`…/api`) and `InpBridgeURL` (`…/api/mt5/status`). Read the generated ingest token from Render’s private environment settings and enter it only in the EA input.
4. Add the HTTPS bridge origin to MetaTrader’s WebRequest allowlist, rebuild/redeploy the Lovable frontend, then sign in with `DASHBOARD_PASSWORD`.

The blueprint uses Render’s free plan and in-memory telemetry; it may be restarted and will lose its last snapshot until the EA posts again. For higher availability, choose an always-on plan in Render (this can incur charges) and consider durable storage if event history must survive restarts. No paid resources are created by this repository change.

Run the frontend production build with:

```bash
npm run build
```

To connect or sync the repository in Lovable:

1. Open Lovable and choose **New project** -> **Import from GitHub**.
2. Select `Waimeri018/forex-robot`.
3. Lovable will use the root `package.json` and deploy the Vite app.
4. Push changes to the `main` branch to update the GitHub source; Lovable should show the revision and rebuild according to that project's GitHub sync settings.
