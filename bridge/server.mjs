import { createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { createServer } from "node:http";
import { resolve } from "node:path";
import { pathToFileURL, URL } from "node:url";

const BODY_LIMIT = 16 * 1024;
const SESSION_TTL_SECONDS = 8 * 60 * 60;
const MAX_EVENTS = 10;

function hash(value) {
  return createHash("sha256").update(value).digest();
}

function safeEqual(left, right) {
  return timingSafeEqual(hash(left), hash(right));
}

function createSession(secret, expiresAt) {
  const nonce = randomBytes(24).toString("base64url");
  const payload = `${expiresAt}.${nonce}`;
  const signature = createHmac("sha256", secret).update(payload).digest("base64url");
  return `${payload}.${signature}`;
}

function isValidSession(value, secret, activeSessions, now = Date.now()) {
  if (!value) return false;
  const [expires, nonce, signature, ...rest] = value.split(".");
  const expiresAt = Number(expires);
  if (rest.length || !nonce || !signature) return false;
  if (!Number.isSafeInteger(expiresAt) || expiresAt <= now) return false;
  const expected = createHmac("sha256", secret)
    .update(`${expiresAt}.${nonce}`)
    .digest("base64url");
  return safeEqual(signature, expected) && activeSessions.has(value);
}

async function readJson(request) {
  const chunks = [];
  let bytes = 0;
  for await (const chunk of request) {
    bytes += chunk.length;
    if (bytes > BODY_LIMIT) {
      const error = new Error("Request body is too large.");
      error.statusCode = 413;
      throw error;
    }
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    const error = new Error("Request body must be valid JSON.");
    error.statusCode = 400;
    throw error;
  }
}

function validStatus(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const params = value.parameters;
  const exactKeys = (object, expected) =>
    Object.keys(object).length === expected.length &&
    expected.every((key) => Object.hasOwn(object, key));
  return (
    exactKeys(value, [
      "schemaVersion", "eaName", "symbol", "timeframe", "state", "position",
      "reversal", "currency", "equity", "dailyPL", "spread", "protectionPoints",
      "tradingAllowed", "parameters",
    ]) &&
    value.schemaVersion === 1 &&
    typeof value.eaName === "string" && value.eaName.length <= 80 &&
    typeof value.symbol === "string" && value.symbol.length > 0 && value.symbol.length <= 32 &&
    typeof value.timeframe === "string" && value.timeframe.length <= 16 &&
    typeof value.state === "string" && value.state.length <= 40 &&
    typeof value.position === "string" && value.position.length <= 48 &&
    typeof value.reversal === "string" && value.reversal.length <= 24 &&
    typeof value.currency === "string" && /^[A-Z]{3,8}$/.test(value.currency) &&
    Number.isFinite(value.equity) && value.equity >= 0 &&
    Number.isFinite(value.dailyPL) &&
    Number.isFinite(value.spread) && value.spread >= 0 &&
    Number.isFinite(value.protectionPoints) && value.protectionPoints >= 0 &&
    typeof value.tradingAllowed === "boolean" &&
    params && typeof params === "object" && !Array.isArray(params) &&
    exactKeys(params, [
      "riskMode", "fixedLot", "buyEnabled", "sellEnabled", "reversalEnabled",
      "breakEven", "takeProfit",
    ]) &&
    ["riskMode"].every((key) => typeof params[key] === "string" && params[key].length <= 16) &&
    ["fixedLot"].every((key) => Number.isFinite(params[key]) && params[key] >= 0) &&
    ["buyEnabled", "sellEnabled", "reversalEnabled", "breakEven", "takeProfit"]
      .every((key) => typeof params[key] === "boolean")
  );
}

function json(response, statusCode, data, extraHeaders = {}) {
  response.writeHead(statusCode, {
    "Cache-Control": "no-store",
    "Content-Type": "application/json; charset=utf-8",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
    ...extraHeaders,
  });
  response.end(JSON.stringify(data));
}

function isJsonRequest(request) {
  return /^application\/json(?:\s*;|$)/i.test(request.headers["content-type"] ?? "");
}

function rateLimit(store, key, limit, windowMs, now) {
  if (!store.has(key) && store.size >= 10_000) {
    for (const [candidate, item] of store)
      if (now - item.startedAt >= windowMs) store.delete(candidate);
    if (store.size >= 10_000) return false;
  }
  const item = store.get(key);
  if (!item || now - item.startedAt >= windowMs) {
    store.set(key, { startedAt: now, count: 1 });
    return true;
  }
  item.count += 1;
  return item.count <= limit;
}

export function createBridgeServer(config, clock = () => Date.now()) {
  for (const key of ["ingestToken", "dashboardPassword", "sessionSecret", "allowedOrigin"]) {
    if (typeof config[key] !== "string" || config[key].length === 0) {
      throw new Error(`Missing bridge configuration: ${key}`);
    }
  }
  if (!/^[A-Za-z0-9_-]{32,128}$/.test(config.ingestToken) || config.sessionSecret.length < 32 ||
      config.dashboardPassword.length < 12) {
    throw new Error("Ingest token must be 32-128 URL-safe characters; session secret at least 32 and dashboard password at least 12.");
  }

  const allowedOrigins = new Set(config.allowedOrigin.split(",").map((origin) => {
    const value = origin.trim();
    const originUrl = new URL(value);
    if (!["http:", "https:"].includes(originUrl.protocol) ||
        originUrl.origin !== value || originUrl.pathname !== "/")
      throw new Error("ALLOWED_ORIGIN must contain exact http(s) origins without paths.");
    return originUrl.origin;
  }));
  if (allowedOrigins.size === 0)
    throw new Error("Configure at least one ALLOWED_ORIGIN.");
  const staleAfterMs = config.staleAfterMs ?? 20_000;
  if (!Number.isSafeInteger(staleAfterMs) || staleAfterMs < 1000 || staleAfterMs > 300_000)
    throw new Error("Status stale threshold must be between 1000 and 300000 milliseconds.");

  let latest = null;
  let events = [];
  let previousSignature = "";
  const loginAttempts = new Map();
  const ingestAttempts = new Map();
  const activeSessions = new Set();

  const server = createServer(async (request, response) => {
    const now = clock();
    const requestOrigin = request.headers.origin;
    const corsHeaders = {};
    if (allowedOrigins.has(requestOrigin)) {
      corsHeaders["Access-Control-Allow-Origin"] = requestOrigin;
      corsHeaders.Vary = "Origin";
    }

    if (request.method === "OPTIONS") {
      if (!allowedOrigins.has(requestOrigin)) return json(response, 403, { error: "Origin not allowed." });
      response.writeHead(204, {
        ...corsHeaders,
        "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
        "Access-Control-Allow-Headers": "Content-Type, Authorization",
        "Access-Control-Max-Age": "600",
      });
      return response.end();
    }
    if (requestOrigin && !allowedOrigins.has(requestOrigin)) {
      return json(response, 403, { error: "Origin not allowed." });
    }

    const path = new URL(request.url, "http://localhost").pathname;
    try {
      if (request.method === "GET" && path === "/api/healthz") {
        return json(response, 200, { ok: true }, corsHeaders);
      }

      if (request.method === "POST" && path === "/api/login") {
        if (!allowedOrigins.has(requestOrigin))
          return json(response, 403, { error: "Origin not allowed." }, corsHeaders);
        if (!isJsonRequest(request))
          return json(response, 415, { error: "Content-Type must be application/json." }, corsHeaders);
        const remote = request.socket.remoteAddress ?? "unknown";
        if (!rateLimit(loginAttempts, remote, 10, 15 * 60_000, now)) {
          return json(response, 429, { error: "Too many login attempts." }, corsHeaders);
        }
        const body = await readJson(request);
        if (!body || typeof body !== "object" || Array.isArray(body) ||
            typeof body.password !== "string" || !safeEqual(body.password, config.dashboardPassword)) {
          return json(response, 401, { error: "Invalid password." }, corsHeaders);
        }
        for (const session of activeSessions) {
          const expiresAt = Number(session.split(".", 1)[0]);
          if (!Number.isSafeInteger(expiresAt) || expiresAt <= now)
            activeSessions.delete(session);
        }
        if (activeSessions.size >= 10_000)
          return json(response, 503, { error: "Maximum active dashboard sessions reached." }, corsHeaders);
        const expiresAt = now + SESSION_TTL_SECONDS * 1000;
        const token = createSession(config.sessionSecret, expiresAt);
        activeSessions.add(token);
        loginAttempts.delete(remote);
        return json(response, 200, { ok: true, token, expiresAt }, corsHeaders);
      }

      if (request.method === "POST" && path === "/api/logout") {
        if (!allowedOrigins.has(requestOrigin))
          return json(response, 403, { error: "Origin not allowed." }, corsHeaders);
        const value = request.headers.authorization ?? "";
        if (value.startsWith("Bearer "))
          activeSessions.delete(value.slice(7));
        return json(response, 200, { ok: true }, corsHeaders);
      }

      if (request.method === "POST" && path === "/api/mt5/status") {
        if (!isJsonRequest(request))
          return json(response, 415, { error: "Content-Type must be application/json." }, corsHeaders);
        const remote = request.socket.remoteAddress ?? "unknown";
        if (!rateLimit(ingestAttempts, remote, 120, 60_000, now)) {
          return json(response, 429, { error: "Telemetry rate limit exceeded." }, corsHeaders);
        }
        const authorization = request.headers.authorization ?? "";
        const suppliedToken = authorization.startsWith("Bearer ") ? authorization.slice(7) : "";
        if (!safeEqual(suppliedToken, config.ingestToken)) {
          return json(response, 401, { error: "Invalid ingest credentials." }, corsHeaders);
        }
        const body = await readJson(request);
        if (!validStatus(body)) {
          return json(response, 400, { error: "Telemetry payload has an invalid schema." }, corsHeaders);
        }
        const signature = `${body.state}|${body.position}|${body.reversal}|${body.tradingAllowed}`;
        if (signature !== previousSignature) {
          events.unshift({
            time: new Date(now).toISOString(),
            label: `${body.symbol}: ${body.state.replaceAll("_", " ")} · ${body.position}`,
            tone: body.dailyPL < 0 ? "negative" : body.position === "NONE" ? "neutral" : "positive",
          });
          events = events.slice(0, MAX_EVENTS);
          previousSignature = signature;
        }
        latest = { ...body, receivedAt: new Date(now).toISOString() };
        return json(response, 202, { accepted: true }, corsHeaders);
      }

      if (request.method === "GET" && path === "/api/status") {
        if (!allowedOrigins.has(requestOrigin))
          return json(response, 403, { error: "Origin not allowed." }, corsHeaders);
        const authorization = request.headers.authorization ?? "";
        const sessionToken = authorization.startsWith("Bearer ") ? authorization.slice(7) : "";
        if (!isValidSession(sessionToken, config.sessionSecret, activeSessions, now)) {
          return json(response, 401, { error: "Authentication required." }, corsHeaders);
        }
        for (const session of activeSessions) {
          const expiresAt = Number(session.split(".", 1)[0]);
          if (!Number.isSafeInteger(expiresAt) || expiresAt <= now)
            activeSessions.delete(session);
        }
        const fresh = latest && now - Date.parse(latest.receivedAt) <= staleAfterMs;
        const payload = latest
          ? {
              ...latest,
              connected: Boolean(fresh),
              preview: false,
              updatedAt: latest.receivedAt,
              events: events.length ? events : [{
                time: latest.receivedAt,
                label: "Telemetry bridge connected",
                tone: "positive",
              }],
            }
          : {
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
        return json(response, 200, payload, corsHeaders);
      }

      return json(response, 404, { error: "Not found." }, corsHeaders);
    } catch (error) {
      const status = Number.isInteger(error.statusCode) ? error.statusCode : 500;
      if (status === 500) console.error("[bridge] Request failed:", error);
      return json(response, status, { error: status === 500 ? "Internal server error." : error.message }, corsHeaders);
    }
  });

  server.requestTimeout = 10_000;
  server.headersTimeout = 5_000;
  server.keepAliveTimeout = 5_000;
  return server;
}

function requiredEnv(name) {
  const value = process.env[name];
  if (!value) throw new Error(`Set ${name} before starting the bridge.`);
  return value;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const server = createBridgeServer({
    ingestToken: requiredEnv("MT5_INGEST_TOKEN"),
    dashboardPassword: requiredEnv("DASHBOARD_PASSWORD"),
    sessionSecret: requiredEnv("SESSION_SECRET"),
    allowedOrigin: requiredEnv("ALLOWED_ORIGIN"),
    staleAfterMs: Number(process.env.STATUS_STALE_MS ?? 20_000),
  });
  const port = Number(process.env.PORT ?? 8787);
  const host = process.env.HOST ?? "127.0.0.1";
  server.listen(port, host, () => {
    console.log(`[bridge] Listening on port ${port}; allowed dashboard origins configured.`);
  });
}
