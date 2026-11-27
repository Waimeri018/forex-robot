import test from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { createBridgeServer } from "./server.mjs";

const config = {
  ingestToken: "ingest-secret-for-tests-at-least-32-chars",
  dashboardPassword: "dashboard-test-password",
  sessionSecret: "session-secret-for-tests-at-least-32-chars",
  allowedOrigin: "http://localhost:5173",
  staleAfterMs: 1000,
};

const telemetry = {
  schemaVersion: 1,
  eaName: "PROFIT PILOT V16",
  symbol: "EURUSD",
  timeframe: "M1",
  state: "BULLISH_ACTIVE",
  position: "BUY 0.01",
  reversal: "NONE",
  currency: "USD",
  equity: 1200.5,
  dailyPL: -2.25,
  spread: 11,
  protectionPoints: 25,
  tradingAllowed: true,
  parameters: {
    riskMode: "Fixed",
    fixedLot: 0.01,
    buyEnabled: true,
    sellEnabled: true,
    reversalEnabled: true,
    breakEven: true,
    takeProfit: false,
  },
};

async function setup(t, configOverride = config) {
  let now = 1_800_000_000_000;
  const server = createBridgeServer(configOverride, () => now);
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => new Promise((resolve) => server.close(resolve)));
  return {
    base: `http://127.0.0.1:${server.address().port}`,
    setTime(value) { now = value; },
  };
}

function originHeaders(extra = {}) {
  return { Origin: config.allowedOrigin, ...extra };
}

async function login(base) {
  return fetch(`${base}/api/login`, {
    method: "POST",
    headers: originHeaders({ "Content-Type": "application/json" }),
    body: JSON.stringify({ password: config.dashboardPassword }),
  });
}

test("requires strong bridge secrets and an exact dashboard origin", () => {
  assert.throws(() => createBridgeServer({ ...config, ingestToken: "short" }), /Ingest token must be/);
  assert.throws(() => createBridgeServer({ ...config, allowedOrigin: "http://localhost:5173/path" }), /exact http\(s\) origin/);
});
test("protects dashboard reads and rejects bad ingest tokens", async (t) => {
  const { base } = await setup(t);
  const unauthenticated = await fetch(`${base}/api/status`, { headers: originHeaders() });
  assert.equal(unauthenticated.status, 401);

  const wrongOrigin = await fetch(`${base}/api/login`, {
    method: "POST",
    headers: { Origin: "https://attacker.example", "Content-Type": "application/json" },
    body: JSON.stringify({ password: config.dashboardPassword }),
  });
  assert.equal(wrongOrigin.status, 403);

  const invalidLoginBody = await fetch(`${base}/api/login`, {
    method: "POST",
    headers: originHeaders({ "Content-Type": "application/json" }),
    body: "null",
  });
  assert.equal(invalidLoginBody.status, 401);

  const wrongContentType = await fetch(`${base}/api/mt5/status`, {
    method: "POST",
    headers: originHeaders({ Authorization: `Bearer ${config.ingestToken}`, "Content-Type": "text/plain" }),
    body: JSON.stringify(telemetry),
  });
  assert.equal(wrongContentType.status, 415);

  const rejected = await fetch(`${base}/api/mt5/status`, {
    method: "POST",
    headers: originHeaders({ Authorization: "Bearer wrong", "Content-Type": "application/json" }),
    body: JSON.stringify(telemetry),
  });
  assert.equal(rejected.status, 401);
});

test("ingests authenticated telemetry and serves it to a logged-in dashboard", async (t) => {
  const { base } = await setup(t);
  const ingest = await fetch(`${base}/api/mt5/status`, {
    method: "POST",
    headers: originHeaders({
      Authorization: `Bearer ${config.ingestToken}`,
      "Content-Type": "application/json",
    }),
    body: JSON.stringify(telemetry),
  });
  assert.equal(ingest.status, 202);

  const loginResponse = await login(base);
  assert.equal(loginResponse.status, 200);
  const { token } = await loginResponse.json();
  const dashboard = await fetch(`${base}/api/status`, {
    headers: originHeaders({ Authorization: `Bearer ${token}` }),
  });
  assert.equal(dashboard.status, 200);
  const status = await dashboard.json();
  assert.equal(status.connected, true);
  assert.equal(status.equity, telemetry.equity);
  assert.equal(status.position, telemetry.position);
  assert.equal(status.events[0].label.includes("BULLISH ACTIVE"), true);

  const logout = await fetch(`${base}/api/logout`, {
    method: "POST",
    headers: originHeaders({ Authorization: `Bearer ${token}` }),
  });
  assert.equal(logout.status, 200);
  const revoked = await fetch(`${base}/api/status`, {
    headers: originHeaders({ Authorization: `Bearer ${token}` }),
  });
  assert.equal(revoked.status, 401);
});

test("marks telemetry stale and rejects payloads with invalid shapes", async (t) => {
  const { base, setTime } = await setup(t);
  const ingest = await fetch(`${base}/api/mt5/status`, {
    method: "POST",
    headers: originHeaders({
      Authorization: `Bearer ${config.ingestToken}`,
      "Content-Type": "application/json",
    }),
    body: JSON.stringify({ ...telemetry, equity: "not-a-number" }),
  });
  assert.equal(ingest.status, 400);

  const loginResponse = await login(base);
  const { token } = await loginResponse.json();
  const beforeTelemetry = await fetch(`${base}/api/status`, {
    headers: originHeaders({ Authorization: `Bearer ${token}` }),
  });
  assert.equal((await beforeTelemetry.json()).connected, false);

  await fetch(`${base}/api/mt5/status`, {
    method: "POST",
    headers: originHeaders({
      Authorization: `Bearer ${config.ingestToken}`,
      "Content-Type": "application/json",
    }),
    body: JSON.stringify(telemetry),
  });
  setTime(1_800_000_002_000);
  const stale = await fetch(`${base}/api/status`, {
    headers: originHeaders({ Authorization: `Bearer ${token}` }),
  });
  assert.equal((await stale.json()).connected, false);
});
