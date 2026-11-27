import { useEffect, useState } from "react";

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
  equity: number;
  dailyPL: number;
  spread: number;
  protectionPoints: number;
  updatedAt: string | null;
  parameters: {
    riskMode: string;
    fixedLot: number;
    buyEnabled: boolean;
    sellEnabled: boolean;
    reversalEnabled: boolean;
    breakEven: boolean;
    takeProfit: boolean;
  };
  events: EventItem[];
};

const fallback: EAStatus = {
  connected: false,
  preview: true,
  symbol: "EURUSD",
  timeframe: "M1",
  state: "ANALYZING",
  position: "NONE",
  reversal: "NONE",
  equity: 10000,
  dailyPL: 0,
  spread: 12,
  protectionPoints: 25,
  updatedAt: null,
  parameters: {
    riskMode: "Fixed",
    fixedLot: 0.01,
    buyEnabled: true,
    sellEnabled: true,
    reversalEnabled: true,
    breakEven: true,
    takeProfit: false,
  },
  events: [{ time: "Preview", label: "Waiting for MT5 status", tone: "neutral" }],
};

function formatMoney(value: number) {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    maximumFractionDigits: 2,
  }).format(value);
}

function App() {
  const [status, setStatus] = useState<EAStatus>(fallback);
  const [lastChecked, setLastChecked] = useState<Date | null>(null);
  const [loading, setLoading] = useState(false);

  async function loadStatus() {
    setLoading(true);
    try {
      const response = await fetch(`/ea-status.json?t=${Date.now()}`, { cache: "no-store" });
      if (response.ok) {
        const payload = (await response.json()) as EAStatus;
        setStatus(payload);
      }
    } catch {
      setStatus(fallback);
    } finally {
      setLoading(false);
      setLastChecked(new Date());
    }
  }

  useEffect(() => {
    void loadStatus();
    const interval = window.setInterval(() => void loadStatus(), 5000);
    return () => window.clearInterval(interval);
  }, []);

  const plPositive = status.dailyPL >= 0;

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
        <button className="avatar" title="Account">WP</button>
      </aside>

      <section className="workspace">
        <header className="topbar">
          <div>
            <p className="eyebrow">Automated trading desk</p>
            <h1>Profit Pilot <span>V16</span></h1>
          </div>
          <div className="header-actions">
            <div className={`connection ${status.connected ? "online" : ""}`}>
              <span className="status-dot" />
              {status.connected ? "MT5 connected" : status.preview ? "Preview mode" : "Disconnected"}
            </div>
            <button className="refresh" onClick={() => void loadStatus()} disabled={loading}>
              <span className={loading ? "refresh-icon spinning" : "refresh-icon"} />
              Refresh
            </button>
          </div>
        </header>

        {status.preview && (
          <div className="notice">
            <span className="notice-icon">i</span>
            <div>
              <strong>Dashboard preview</strong>
              <p>MT5 is not publishing live status yet. Values refresh automatically every 5 seconds.</p>
            </div>
          </div>
        )}

        <div className="metrics">
          <article className="metric-card featured">
            <div className="metric-heading">
              <span>Account equity</span>
              <span className="metric-icon">◎</span>
            </div>
            <strong>{formatMoney(status.equity)}</strong>
            <div className={`metric-change ${plPositive ? "positive" : "negative"}`}>
              <span>{plPositive ? "+" : ""}{formatMoney(status.dailyPL)}</span>
              <small>today</small>
            </div>
          </article>

          <article className="metric-card">
            <div className="metric-heading">
              <span>Market state</span>
              <span className="pulse-dot" />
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
            <strong>{status.protectionPoints} <em>pts</em></strong>
            <small>{status.spread} point spread</small>
          </article>
        </div>

        <div className="content-grid">
          <section className="panel market-panel">
            <div className="panel-header">
              <div>
                <p className="section-kicker">Execution overview</p>
                <h2>{status.symbol} momentum</h2>
              </div>
              <span className="timeframe">{status.timeframe}</span>
            </div>
            <div className="chart-preview" aria-label="Momentum chart preview">
              <div className="chart-grid" />
              <svg viewBox="0 0 760 260" preserveAspectRatio="none" role="img">
                <defs>
                  <linearGradient id="area" x1="0" y1="0" x2="0" y2="1">
                    <stop offset="0%" stopColor="#25d9a2" stopOpacity=".28" />
                    <stop offset="100%" stopColor="#25d9a2" stopOpacity="0" />
                  </linearGradient>
                </defs>
                <path className="chart-area" d="M0 220 C70 210 90 175 145 188 C210 202 220 150 270 164 C330 181 350 120 405 136 C460 153 485 88 535 104 C590 120 625 70 680 82 C720 90 740 55 760 48 L760 260 L0 260 Z" />
                <path className="chart-line" d="M0 220 C70 210 90 175 145 188 C210 202 220 150 270 164 C330 181 350 120 405 136 C460 153 485 88 535 104 C590 120 625 70 680 82 C720 90 740 55 760 48" />
              </svg>
              <div className="chart-label">Waiting for indicator values</div>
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
            <Parameter label="Fixed lot" value={String(status.parameters.fixedLot)} />
            <Parameter label="Buy" value={status.parameters.buyEnabled ? "Enabled" : "Disabled"} />
            <Parameter label="Sell" value={status.parameters.sellEnabled ? "Enabled" : "Disabled"} />
            <Parameter label="Reversal" value={status.parameters.reversalEnabled ? "Enabled" : "Disabled"} />
            <Parameter label="Break-even" value={status.parameters.breakEven ? "Enabled" : "Disabled"} />
            <Parameter label="Fixed take-profit" value={status.parameters.takeProfit ? "Enabled" : "Disabled"} />
          </div>
        </section>

        <footer>
          <span>Updated {lastChecked ? lastChecked.toLocaleTimeString() : "—"}</span>
          <span>Source: Waimeri018/forex-robot</span>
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
