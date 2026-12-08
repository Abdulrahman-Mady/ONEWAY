const test = require("node:test");
const assert = require("node:assert/strict");

const {
  DEFAULT_LIVE_MODEL,
  buildConstrainedWsUrl,
  requestGeminiEphemeralToken,
  resolveEffectiveRole,
} = require("./live_assistant");

test("buildConstrainedWsUrl targets BidiGenerateContentConstrained with encoded access_token", () => {
  const url = buildConstrainedWsUrl("v1alpha", "auth_tokens/abc+123/xyz");
  assert.ok(url.startsWith("wss://generativelanguage.googleapis.com/ws/"));
  assert.ok(url.includes("v1alpha.GenerativeService.BidiGenerateContentConstrained"));
  assert.ok(url.includes("access_token=auth_tokens%2Fabc%2B123%2Fxyz"));
  assert.ok(!url.includes("key="));
});

test("requestGeminiEphemeralToken succeeds on v1alpha and returns constrained wsUrl", async () => {
  const calls = [];
  const fakeFetch = async (url, init) => {
    calls.push({ url, init });
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({ name: "auth_tokens/tok_live_123" }),
    };
  };

  const res = await requestGeminiEphemeralToken("secret-key", {
    fetchImpl: fakeFetch,
    nowMs: Date.UTC(2026, 11, 8, 6, 0, 0),
  });

  assert.equal(res.ok, true);
  assert.equal(res.token, "auth_tokens/tok_live_123");
  assert.equal(res.apiVersion, "v1alpha");
  assert.equal(res.model, DEFAULT_LIVE_MODEL);
  assert.ok(res.wsUrl.includes("BidiGenerateContentConstrained"));
  assert.equal(calls.length, 1);
  assert.equal(calls[0].init.headers["x-goog-api-key"], "secret-key");
  const body = JSON.parse(calls[0].init.body);
  assert.equal(body.uses, 1);
});

test("requestGeminiEphemeralToken falls back to v1beta when v1alpha rejects", async () => {
  const urls = [];
  const fakeFetch = async (url) => {
    urls.push(url);
    if (url.includes("/v1alpha/")) {
      return { ok: false, status: 404, text: async () => JSON.stringify({ error: { message: "not found" } }) };
    }
    return {
      ok: true,
      status: 200,
      text: async () => JSON.stringify({ name: "auth_tokens/tok_beta_999" }),
    };
  };

  const res = await requestGeminiEphemeralToken("secret-key", { fetchImpl: fakeFetch });
  assert.equal(res.ok, true);
  assert.equal(res.apiVersion, "v1beta");
  assert.ok(res.wsUrl.includes("v1beta.GenerativeService.BidiGenerateContentConstrained"));
  assert.equal(urls.length, 2);
});

test("resolveEffectiveRole never lets a Firestore user doc escalate to admin", () => {
  assert.equal(resolveEffectiveRole({ superAdmin: true }, { role: "user" }), "superAdmin");
  assert.equal(resolveEffectiveRole({ role: "admin" }, { role: "user" }), "admin");
  assert.equal(resolveEffectiveRole({ role: "user" }, { role: "admin" }), "user");
  assert.equal(resolveEffectiveRole({}, { role: "businessOwner" }), "businessOwner");
  assert.equal(resolveEffectiveRole({}, {}), "user");
});

test("token request locks model, audio replies and captions; app keeps prompt and tools", async () => {
  const { buildTokenRequest, DAILY_LIVE_SESSION_LIMIT, SESSION_LIFETIME_MS } = require("./live_assistant");
  const body = buildTokenRequest({
    model: "models/x-live", expireTime: "2026-12-08T10:10:00Z", newSessionExpireTime: "2026-12-08T10:02:00Z",
  });
  assert.equal(body.uses, 1);
  assert.equal(body.liveConnectConstraints.model, "models/x-live");
  assert.deepEqual(body.liveConnectConstraints.config.responseModalities, ["AUDIO"]);
  assert.deepEqual(body.liveConnectConstraints.config.inputAudioTranscription, {});
  assert.deepEqual(body.liveConnectConstraints.config.outputAudioTranscription, {});
  assert.deepEqual(body.lockAdditionalFields, []);
  assert.equal(DAILY_LIVE_SESSION_LIMIT, 10);
  assert.equal(SESSION_LIFETIME_MS, 10 * 60 * 1000);

  // requestGeminiEphemeralToken really sends that body.
  const { requestGeminiEphemeralToken } = require("./live_assistant");
  let sent = null;
  await requestGeminiEphemeralToken("k", {
    nowMs: Date.parse("2026-12-08T10:00:00Z"),
    model: "models/x-live",
    fetchImpl: async (_url, init) => {
      sent = JSON.parse(init.body);
      return { ok: true, status: 200, text: async () => JSON.stringify({ name: "auth_tokens/t" }) };
    },
  });
  assert.equal(sent.expireTime, "2026-12-08T10:10:00.000Z");
  assert.equal(sent.liveConnectConstraints.model, "models/x-live");
});
