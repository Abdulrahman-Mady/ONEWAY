const DEFAULT_LIVE_MODEL = "models/gemini-2.5-flash-native-audio-preview-12-2025";
// Cost and abuse limits (audit SEC-04): 10 sessions a day of at most 10
// minutes each, i.e. at most 100 minutes of live audio per user per day.
const DAILY_LIVE_SESSION_LIMIT = 10;
const SESSION_LIFETIME_MS = 10 * 60 * 1000; // 10 minutes max session
const CONNECT_WINDOW_MS = 2 * 60 * 1000; // 2 minutes to open WebSocket

function configuredGeminiKey(readLegacyConfig) {
  return (
    process.env.GEMINI_API_KEY ||
    (typeof readLegacyConfig === "function"
      ? readLegacyConfig("oneway", "gemini_api_key")
      : "") ||
    ""
  ).trim();
}

function configuredLiveModel() {
  const raw = (process.env.GEMINI_LIVE_MODEL || DEFAULT_LIVE_MODEL).trim();
  if (!raw) return DEFAULT_LIVE_MODEL;
  return raw.startsWith("models/") ? raw : `models/${raw}`;
}

function buildConstrainedWsUrl(apiVersion, tokenName) {
  return (
    `wss://generativelanguage.googleapis.com/ws/` +
    `google.ai.generativelanguage.${apiVersion}.GenerativeService.BidiGenerateContentConstrained` +
    `?access_token=${encodeURIComponent(tokenName)}`
  );
}

// Setup fields the server locks on every token. They overwrite whatever the
// app sends; every other setup field (system instruction, tools, voice)
// stays the app's, which builds them from the user's profile and language.
const LOCKED_SETUP_FIELDS = [
  "model",
  "generationConfig.responseModalities",
  "inputAudioTranscription",
  "outputAudioTranscription",
];

/**
 * Body of the auth_tokens request (REST AuthToken). The token is locked to
 * the model, to audio replies and to transcription (captions), so it cannot
 * be reused for another model or as a free text model.
 * `fieldMask` must list the locked fields: an empty mask would make Gemini
 * ignore the app's whole setup message, tools and instructions included.
 */
function buildTokenRequest({ model, expireTime, newSessionExpireTime }) {
  return {
    uses: 1,
    expireTime,
    newSessionExpireTime,
    bidiGenerateContentSetup: {
      model,
      generationConfig: { responseModalities: ["AUDIO"] },
      inputAudioTranscription: {},
      outputAudioTranscription: {},
    },
    fieldMask: LOCKED_SETUP_FIELDS.join(","),
  };
}

/**
 * Mints a single-use short-lived Gemini Live ephemeral token so the Flutter
 * client connects directly over WebSocket without ever seeing GEMINI_API_KEY.
 *
 * Tries v1alpha first (primary ephemeral-token endpoint), falling back to
 * v1beta if Google promotes or migrates the route, and returns the matching
 * constrained WebSocket URL.
 */
async function requestGeminiEphemeralToken(apiKey, {
  fetchImpl = globalThis.fetch,
  nowMs = Date.now(),
  model = configuredLiveModel(),
} = {}) {
  const expireTime = new Date(nowMs + SESSION_LIFETIME_MS).toISOString();
  const newSessionExpireTime = new Date(nowMs + CONNECT_WINDOW_MS).toISOString();

  const body = JSON.stringify(buildTokenRequest({
    model,
    expireTime,
    newSessionExpireTime,
  }));

  const versions = ["v1alpha", "v1beta"];
  let lastError = "Failed to create Gemini Live ephemeral token.";

  for (const apiVersion of versions) {
    const endpoint = `https://generativelanguage.googleapis.com/${apiVersion}/auth_tokens`;
    try {
      const response = await fetchImpl(endpoint, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": apiKey,
        },
        body,
      });

      const rawText = await response.text();
      let json = null;
      try {
        json = rawText ? JSON.parse(rawText) : null;
      } catch (_) {
        json = null;
      }

      if (response.ok && typeof json?.name === "string" && json.name.trim()) {
        const token = json.name.trim();
        return {
          ok: true,
          token,
          apiVersion,
          model,
          wsUrl: buildConstrainedWsUrl(apiVersion, token),
          expiresAt: expireTime,
        };
      }

      lastError =
        json?.error?.message ||
        `HTTP ${response.status} from ${apiVersion}/auth_tokens`;
    } catch (err) {
      lastError = String(err?.message || err);
    }
  }

  return { ok: false, error: lastError };
}

function resolveEffectiveRole(authToken, userDocData) {
  if (authToken?.superAdmin === true) return "superAdmin";
  const claimRole = typeof authToken?.role === "string" ? authToken.role : "";
  if (claimRole === "admin" || claimRole === "superAdmin") return claimRole;
  if (claimRole === "businessOwner") return "businessOwner";
  const docRole = typeof userDocData?.role === "string" ? userDocData.role : "";
  if (docRole === "businessOwner") return "businessOwner";
  return "user";
}

async function consumeLiveSessionQuota(db, FieldValue, uid) {
  const day = new Date().toISOString().slice(0, 10);
  const ref = db.collection("assistantLiveUsage").doc(uid);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const d = snap.exists ? snap.data() : {};
    const sameDay = d.day === day;
    const sessions = sameDay ? Number(d.sessions || 0) : 0;
    if (sessions >= DAILY_LIVE_SESSION_LIMIT) {
      return { allowed: false, remaining: 0 };
    }
    tx.set(
      ref,
      {
        day,
        sessions: sessions + 1,
        updated_at: FieldValue.serverTimestamp(),
      },
      { merge: true },
    );
    return {
      allowed: true,
      remaining: DAILY_LIVE_SESSION_LIMIT - (sessions + 1),
    };
  });
}

function createLiveAssistantSessionHandler({
  functions,
  db,
  FieldValue,
  readLegacyConfig,
  writeAuditLog,
}) {
  return functions
    .runWith({ secrets: ["GEMINI_API_KEY"] })
    .https.onCall(async (data, context) => {
      if (!context.auth?.uid) {
        throw new functions.https.HttpsError(
          "unauthenticated",
          "Authentication is required to start a live voice session.",
        );
      }

      const uid = context.auth.uid;
      if (context.auth.token?.firebase?.sign_in_provider === "anonymous") {
        throw new functions.https.HttpsError(
          "permission-denied",
          "Please sign in with an account to use the live voice assistant.",
        );
      }

      const apiKey = configuredGeminiKey(readLegacyConfig);
      if (!apiKey) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          "GEMINI_API_KEY is not configured on the server.",
        );
      }

      const quota = await consumeLiveSessionQuota(db, FieldValue, uid);
      if (!quota.allowed) {
        throw new functions.https.HttpsError(
          "resource-exhausted",
          "Daily live assistant session limit reached. Please try again tomorrow.",
        );
      }

      const userSnap = await db.collection("users").doc(uid).get().catch(() => null);
      const userData = userSnap?.exists ? (userSnap.data() || {}) : {};
      const role = resolveEffectiveRole(context.auth.token, userData);

      const tokenResult = await requestGeminiEphemeralToken(apiKey);
      if (!tokenResult.ok) {
        await writeAuditLog({
          actorUid: uid,
          action: "live_assistant_token_failed",
          targetUid: uid,
          metadata: { error: String(tokenResult.error).slice(0, 200) },
        }).catch(() => {});
        throw new functions.https.HttpsError(
          "unavailable",
          "Could not start a live voice session right now. Please try again.",
        );
      }

      const locale = data?.locale === "en" ? "en" : "ar";
      await writeAuditLog({
        actorUid: uid,
        action: "live_assistant_session_started",
        targetUid: uid,
        metadata: {
          role,
          locale,
          apiVersion: tokenResult.apiVersion,
          model: tokenResult.model,
          // Whether the request carried a valid App Check token. Collected
          // before turning on enforcement, so it never locks out real users.
          app_check: Boolean(context.app),
        },
      }).catch(() => {});

      return {
        token: tokenResult.token,
        wsUrl: tokenResult.wsUrl,
        apiVersion: tokenResult.apiVersion,
        model: tokenResult.model,
        expiresAt: tokenResult.expiresAt,
        role,
        remainingSessionsToday: quota.remaining,
        userProfile: {
          displayName: typeof userData.display_name === "string"
            ? userData.display_name.trim().slice(0, 60)
            : "",
          governorate: typeof userData.governorate === "string"
            ? userData.governorate.trim().slice(0, 40)
            : "",
          mobilityType: typeof userData.mobility_type === "string"
            ? userData.mobility_type.trim().slice(0, 60)
            : "",
        },
      };
    });
}

module.exports = {
  DEFAULT_LIVE_MODEL,
  DAILY_LIVE_SESSION_LIMIT,
  buildConstrainedWsUrl,
  buildTokenRequest,
  LOCKED_SETUP_FIELDS,
  SESSION_LIFETIME_MS,
  configuredLiveModel,
  requestGeminiEphemeralToken,
  resolveEffectiveRole,
  createLiveAssistantSessionHandler,
};
