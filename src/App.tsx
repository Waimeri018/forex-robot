import { FormEvent, useCallback, useEffect, useState } from "react";

type EventItem = {
  time: string;
  label: string;
  tone: "positive" | "negative" | "neutral";
};

type EAStatus = {
  connected: boolean;
  preview: boolean;
  symbol: string;
  timeframe: string;
  state: string;
  position: string;
  reversal: string;
  currency: string | null;
  equity: number | null;
  dailyPL: number | null;
  spread: number | null;
  protectionPoints: number | null;
  updatedAt: string | null;
  receivedAt?: string;
  tradingAllowed?: boolean;
  parameters: {
    riskMode: string;
    fixedLot: number | null;
    buyEnabled: boolean;
    sellEnabled: boolean;
    reversalEnabled: boolean;
    breakEven: boolean;
    takeProfit: boolean;
  };
  events: EventItem[];
};

const apiBase = (import.meta.env.VITE_BRIDGE_API_URL || "/api").replace(/\/$/, "");
const emptyStatus: EAStatus = {
  connected: false,
  preview: false,
  symbol: "—",
  timeframe: "—",
  state: "WAITING_FOR_MT5",
  position: "NONE",
  reversal: "NONE",
  currency: null,
  equity: null,
  dailyPL: null,
  spread: null,
  protectionPoints: null,
  updatedAt: null,
  parameters: {
    riskMode: "—",
    fixedLot: null,
    buyEnabled: false,
    sellEnabled: false,
    reversalEnabled: false,
    breakEven: false,
    takeProfit: false,
  },
  events: [{ time: "—", label: "Waiting for MT5 telemetry", tone: "neutral" }],
};

function formatMoney(value: number | null, currency: string | null) {
  if (value === null || !Number.isFinite(value) || !currency) return "—";
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency,
    maximumFractionDigits: 2,
  }).format(value);
}

function App() {
  const [status, setStatus] = useState<EAStatus>(emptyStatus);
  const [authenticated, setAuthenticated] = useState(false);
  const [sessionToken, setSessionToken] = useState<string | null>(null);
  const [lastChecked, setLastChecked] = useState<Date | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");

  const loadStatus = useCallback(async (token = sessionToken) => {
    if (!token) return;
    try {
      const response = await fetch(`${apiBase}/status`, {
        cache: "no-store",
        headers: { Authorization: `Bearer ${token}` },
      });
      if (response.status === 401) {
        setAuthenticated(false);
        setSessionToken(null);
        return;
      }
      if (!response.ok) throw new Error(`Bridge request failed (${response.status}).`);
      const payload = (await response.json()) as EAStatus;
      setStatus(payload);
      setError("");
    } catch (requestError) {
      setError(requestError instanceof Error ? requestError.message : "Bridge connection failed.");
      setStatus((current) => ({ ...current, connected: false }));
    } finally {
      setLastChecked(new Date());
    }
  }, [sessionToken]);

  useEffect(() => {
    if (!sessionToken) return;
    const interval = window.setInterval(() => void loadStatus(), 5000);
    return () => window.clearInterval(interval);
  }, [sessionToken, loadStatus]);

  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setLoading(true);
    setError("");
    const form = new FormData(event.currentTarget);
    try {
      const response = await fetch(`${apiBase}/login`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ password: form.get("password") }),
      });
      if (!response.ok) {
        const result = await response.json().catch(() => ({}));
        throw new Error(result.error || `Login failed (${response.status}).`);
      }
      const result = await response.json();
      if (typeof result.token !== "string") throw new Error("Bridge did not return a session.");
      setSessionToken(result.token);
      setAuthenticated(true);
      await loadStatus(result.token);
    } catch (requestError) {
      setError(requestError instanceof Error ? requestError.message : "Login failed.");
    } finally {
      setLoading(false);
    }
  }

  async function signOut() {
    if (sessionToken) {
      await fetch(`${apiBase}/logout`, {
        method: "POST",
        headers: { Authorization: `Bearer ${sessionToken}` },
      }).catch(() => undefined);
    }
    setSessionToken(null);
    setAuthenticated(false);
    setStatus(emptyStatus);
  }

  if (!authenticated) {
    return (
      <main className="auth-shell">
        <form className="auth-card" onSubmit={signIn}>
          <div className="brand-mark">P</div>
          <p className="eyebrow">Private trading telemetry</p>
          <h1>Profit Pilot <span>V16</span></h1>
          <p className="auth-copy">Sign in to view the MT5 account status sent to your private bridge.</p>
          <label htmlFor="password">Dashboard password</label>
          <input id="password" name="password" type="password" autoComplete="current-password" required />
          {error && <p className="form-error" role="alert">{error}</p>}
          <button className="sign-in" disabled={loading}>
            {loading ? "Signing in…" : "Sign in securely"}
          </button>
          <small className="privacy-note">Read-only telemetry · no trading controls · session is memory-only</small>
        </form>
      </main>
    );
  }

  const plPositive = (status.dailyPL ?? 0) >= 0;
  const connectionText = status.connected
    ? "MT5 connected"
    : status.receivedAt
      ? "Telemetry stale"
      : "Waiting for MT5";

  return (
    <main className="shell">
      <aside className="rail">
        <div className="brand-mark">P</div>
        <nav aria-label="Main navigation">
          <button className="nav-item active" title="Dashboard" aria-label="Dashboard">
            <span className="grid-icon" />
          </button>
          <button className="nav-item" title="Performance" aria-label="Performance">
            <span className="chart-icon" />
          </button>
          <button className="nav-item" title="Settings" aria-label="Settings">
            <span className="gear-icon" />
          </button>
        </nav>
        <button className="avatar" title="Sign out" onClick={() => void signOut()}>OUT</button>
      </aside>

      <section className="workspace">
        <header className="topbar">
          <div>
            <p className="eyebrow">Automated trading desk · read only</p>
            <h1>Profit Pilot <span>V16</span></h1>
          </div>
          <div className="header-actions">
            <div className={`connection ${status.connected ? "online" : ""}`}>
              <span className="status-dot" />
              {connectionText}
            </div>
            <button className="refresh" onClick={() => void loadStatus()} disabled={loading}>
              <span className={loading ? "refresh-icon spinning" : "refresh-icon"} />
              Refresh
            </button>
          </div>
        </header>

        {!status.connected && (
          <div className="notice">
            <span className="notice-icon">!</span>
            <div>
              <strong>{status.receivedAt ? "MT5 telemetry is stale" : "Waiting for MT5 telemetry"}</strong>
            <p>{error || (status.receivedAt
              ? `Showing the last snapshot from ${new Date(status.receivedAt).toLocaleTimeString()}; no current MT5 updates are arriving.`
              : "Start the EA with its bridge URL and token configured. No account values are shown until telemetry arrives.")}</p>
            </div>
          </div>
        )}

        <div className="metrics">
          <article className="metric-card featured">
            <div className="metric-heading">
              <span>Account equity</span>
              <span className="metric-icon">◎</span>
            </div>
            <strong>{formatMoney(status.equity, status.currency)}</strong>
            <div className={`metric-change ${plPositive ? "positive" : "negative"}`}>
              <span>{status.dailyPL === null ? "—" : `${plPositive ? "+" : ""}${formatMoney(status.dailyPL, status.currency)}`}</span>
              <small>today</small>
            </div>
          </article>

          <article className="metric-card">
            <div className="metric-heading">
              <span>Market state</span>
              <span className={`pulse-dot ${status.connected ? "" : "muted"}`} />
            </div>
            <strong className="state-value">{status.state.replaceAll("_", " ")}</strong>
            <small>{status.symbol} · {status.timeframe}</small>
          </article>

          <article className="metric-card">
            <div className="metric-heading">
              <span>Active position</span>
              <span className="position-symbol">{status.position === "NONE" ? "—" : "↗"}</span>
            </div>
            <strong>{status.position}</strong>
            <small>Reversal: {status.reversal}</small>
          </article>

          <article className="metric-card">
            <div className="metric-heading">
              <span>Protection</span>
              <span className="shield">✓</span>
            </div>
            <strong>{status.protectionPoints ?? "—"} <em>pts</em></strong>
            <small>{status.spread === null ? "—" : `${status.spread} point spread`}</small>
          </article>
        </div>

        <div className="content-grid">
          <section className="panel market-panel">
            <div className="panel-header">
              <div>
                <p className="section-kicker">Execution overview</p>
                <h2>{status.symbol === "—" ? "Market telemetry" : `${status.symbol} momentum`}</h2>
              </div>
              <span className="timeframe">{status.timeframe}</span>
            </div>
            <div className="chart-preview">
              <div className="chart-grid" />
              <div className="chart-empty">
                <span className="chart-empty-icon">⌁</span>
                <strong>Price chart not included in the telemetry feed</strong>
                <small>Live account metrics are read from MT5. No sample price series is displayed.</small>
              </div>
            </div>
          </section>

          <section className="panel activity-panel">
            <div className="panel-header">
              <div>
                <p className="section-kicker">System log</p>
                <h2>Recent activity</h2>
              </div>
            </div>
            <div className="event-list">
              {status.events.map((event, index) => (
                <div className="event" key={`${event.time}-${index}`}>
                  <span className={`event-dot ${event.tone}`} />
                  <div>
                    <strong>{event.label}</strong>
                    <small>{event.time}</small>
                  </div>
                </div>
              ))}
            </div>
          </section>
        </div>

        <section className="panel parameters">
          <div className="panel-header">
            <div>
              <p className="section-kicker">Risk and execution</p>
              <h2>EA parameters</h2>
            </div>
            <a href="https://github.com/Waimeri018/forex-robot" target="_blank" rel="noreferrer">
              View source ↗
            </a>
          </div>
          <div className="parameter-grid">
            <Parameter label="Lot mode" value={status.parameters.riskMode} />
            <Parameter label="Fixed lot" value={status.parameters.fixedLot === null ? "—" : String(status.parameters.fixedLot)} />
            <Parameter label="Buy" value={status.parameters.buyEnabled ? "Enabled" : "Disabled"} />
            <Parameter label="Sell" value={status.parameters.sellEnabled ? "Enabled" : "Disabled"} />
            <Parameter label="Reversal" value={status.parameters.reversalEnabled ? "Enabled" : "Disabled"} />
            <Parameter label="Break-even" value={status.parameters.breakEven ? "Enabled" : "Disabled"} />
            <Parameter label="Fixed take-profit" value={status.parameters.takeProfit ? "Enabled" : "Disabled"} />
            <Parameter label="Trading filters" value={status.tradingAllowed ? "Passed" : "Blocked"} />
          </div>
        </section>

        <footer>
          <span>Last check {lastChecked ? lastChecked.toLocaleTimeString() : "—"}</span>
          <span>{status.updatedAt ? `Last MT5 update ${new Date(status.updatedAt).toLocaleTimeString()}` : "No MT5 update received"}</span>
        </footer>
      </section>
    </main>
  );
}

function Parameter({ label, value }: { label: string; value: string }) {
  return (
    <div className="parameter">
      <span>{label}</span>
      <strong>{value}</strong>
    </div>
  );
}

export default App;
