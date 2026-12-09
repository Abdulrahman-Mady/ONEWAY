// Text assistant callable `assistantQuery` (Gemini generateContent).
//
// Restored from release 1.0.6 (commit 2b46ae5) without changes to its logic:
// installed 1.0.6 apps call it, so it must stay deployed until no supported
// app version uses it (the newer app uses createLiveAssistantSession).
// Removing it from index.js would make the next `firebase deploy --only
// functions` delete it from production.

/**
 * Builds the callable and its pure helpers from index.js dependencies.
 * @return {{assistantQuery: object, rankPlacesForQuery: Function, parseModelJson: Function}}
 */
const { hasValidFieldVisit } = require("./field_visits");

function createAssistantQuery({ functions, db, FieldValue, readLegacyConfig, writeAuditLog }) {
  const out = {};
  // ============================================================================
  // AI Assistant (Gemini 3.8 Flash via Interactions API)
  // Real LLM-backed bilingual (Egyptian Arabic & English) answers, grounded in
  // the verified places collection with multi-turn context, GPS distance,
  // personalized mobility awareness, and rich structured actions.
  // Set the key with:
  //   firebase functions:config:set oneway.gemini_api_key="..."
  // or environment variable GEMINI_API_KEY.
  // If no key is configured the function returns { fallback: true } and the
  // app uses its full local omni-capable engine seamlessly.
  // ============================================================================

  const ASSISTANT_ROUTES = new Set([
    "HomeDashboard",
    "ExploreMap",
    "SearchFilters",
    "SubmitAccessibilityReport",
    "FavoritesPage",
    "EmergencySOS",
    "MyReports",
    "NotificationsPage",
    "SettingsPage",
    "UserProfile",
    "EditProfile",
    "HelpSupportPage",
    "SuggestPlace",
    "BusinessRegistration",
    "BusinessAdminDashboard",
    "PrivacyPolicy",
    "TermsOfUse",
    "AboutApp",
  ]);

  const ASSISTANT_ACTIONS = new Set([
    "SOS",
    "navigate",
    "directions",
    "call_place",
    "favorite_add",
    "favorite_remove",
    "open_place",
    "setting",
    ...ASSISTANT_ROUTES,
  ]);

  const ASSISTANT_SETTINGS = new Set([
    "font_scale",
    "high_contrast",
    "theme_mode",
    "language",
    "voice_feedback",
    "tts_rate",
    "conversation_mode",
    "notifications",
    "mobility_type",
  ]);


  function haversineKm(lat1, lng1, lat2, lng2) {
    const toRad = (deg) => (deg * Math.PI) / 180;
    const dLat = toRad(lat2 - lat1);
    const dLng = toRad(lng2 - lng1);
    const a =
      Math.sin(dLat / 2) * Math.sin(dLat / 2) +
      Math.cos(toRad(lat1)) *
        Math.cos(toRad(lat2)) *
        Math.sin(dLng / 2) *
        Math.sin(dLng / 2);
    return 6371 * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  }

  function configuredGeminiKey() {
    return (
      process.env.GEMINI_API_KEY ||
      readLegacyConfig("oneway", "gemini_api_key") ||
      ""
    ).trim();
  }

  function extractInteractionText(payload) {
    const steps = Array.isArray(payload?.steps) ? payload.steps : [];
    for (let i = steps.length - 1; i >= 0; i -= 1) {
      const step = steps[i];
      if (step?.type !== "model_output") continue;
      const parts = Array.isArray(step.content) ? step.content : [];
      const text = parts
        .filter((p) => p?.type === "text" && typeof p.text === "string")
        .map((p) => p.text)
        .join("")
        .trim();
      if (text) return text;
    }
    return "";
  }

  // --- Assistant helpers -------------------------------------------------------
  // Daily per-user cap keeps the Gemini bill predictable even if someone loops
  // the assistant. Over the cap the app answers with its local engine.
  const DAILY_ASSISTANT_LIMIT = 60;
  const ASSISTANT_PLACES_FOR_MODEL = 20;
  const PLACES_CACHE_MS = 5 * 60 * 1000;
  let placesCache = { at: 0, docs: [] };

  async function consumeAssistantQuota(uid) {
    const day = new Date().toISOString().slice(0, 10);
    const ref = db.collection("assistantUsage").doc(uid);
    return db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const d = snap.exists ? snap.data() : {};
      const count = d.day === day ? Number(d.count || 0) : 0;
      if (count >= DAILY_ASSISTANT_LIMIT) return false;
      tx.set(ref, { day, count: count + 1, updated_at: FieldValue.serverTimestamp() });
      return true;
    });
  }

  // Published places, cached per instance so each question costs one read at most
  // every few minutes instead of hundreds.
  async function publishedPlaces() {
    if (Date.now() - placesCache.at < PLACES_CACHE_MS && placesCache.docs.length > 0) {
      return placesCache.docs;
    }
    const snap = await db
      .collection("places")
      .where("verification_status", "==", "verified")
      .limit(500)
      .get();
    placesCache = { at: Date.now(), docs: snap.docs.map((d) => ({ id: d.id, data: d.data() })) };
    return placesCache.docs;
  }

  function normalizeArabic(text) {
    return String(text || "")
      .toLowerCase()
      .replace(/[\u064B-\u065F\u0670\u0640]/g, "")
      .replace(/[أإآٱ]/g, "ا")
      .replace(/ى/g, "ي")
      .replace(/ة/g, "ه")
      .replace(/ؤ/g, "و")
      .replace(/ئ/g, "ي");
  }

  // Ranks places for the question: places whose name, category or area appear in
  // the question first, then the nearest ones. Exported for tests.
  function rankPlacesForQuery(docs, query, userLoc, limit) {
    const words = normalizeArabic(query)
      .split(/[^\p{L}\p{N}]+/u)
      .filter((w) => w.length >= 3);
    const scored = docs.map(({ id, data: p }) => {
      const loc = p.location;
      let distanceKm = null;
      if (userLoc && loc && typeof loc.latitude === "number" && typeof loc.longitude === "number") {
        distanceKm = Number(haversineKm(userLoc.lat, userLoc.lng, loc.latitude, loc.longitude).toFixed(1));
      }
      const hay = normalizeArabic([p.name, p.category, p.city, p.governorate].join(" "));
      const hits = words.filter((w) => hay.includes(w)).length;
      return { id, p, distanceKm, hits };
    });
    scored.sort((a, b) =>
      (b.hits - a.hits) ||
      ((a.distanceKm ?? Number.MAX_VALUE) - (b.distanceKm ?? Number.MAX_VALUE)));
    return scored.slice(0, limit).map(({ id, p, distanceKm }) => ({
      id,
      name: p.name,
      category: p.category,
      city: p.city,
      governorate: p.governorate,
      rating: p.rating,
      phone: p.phone_number || "",
      hours: p.opening_hours || "",
      distanceKm,
      fieldVerified: hasValidFieldVisit(p),
      features: p.accessibility_features || {},
    }));
  }
  out.rankPlacesForQuery = rankPlacesForQuery;

  // --- Gemini (standard generateContent API) ---------------------------------
  // The model is picked from the models this key can use, newest Flash first, so
  // a retired model name never silently breaks the assistant. GEMINI_MODEL
  // (environment variable) pins one explicitly.
  const GEMINI_BASE = "https://generativelanguage.googleapis.com/v1beta";
  let geminiModel = (process.env.GEMINI_MODEL || "").trim();

  function modelVersion(name) {
    const m = /gemini-(\d+(?:\.\d+)?)/.exec(name);
    return m ? Number(m[1]) : 0;
  }

  async function pickGeminiModel(apiKey) {
    const resp = await fetch(`${GEMINI_BASE}/models?pageSize=200`, {
      headers: { "x-goog-api-key": apiKey },
    });
    if (!resp.ok) {
      console.error("assistantQuery: listing models failed", resp.status, (await resp.text()).slice(0, 300));
      return "";
    }
    const body = await resp.json();
    const usable = (body.models || [])
      .filter((m) => (m.supportedGenerationMethods || []).includes("generateContent"))
      .map((m) => String(m.name || "").replace(/^models\//, ""))
      .filter((n) => /^gemini-[\d.]+-flash/.test(n) &&
        !/(lite|image|tts|audio|live|thinking|exp|preview|embedding|8b)/.test(n));
    usable.sort((a, b) =>
      (modelVersion(b) - modelVersion(a)) ||
      // Prefer the plain alias ("gemini-2.5-flash") over dated variants.
      (a.length - b.length));
    console.info("assistantQuery: usable models", usable.slice(0, 5));
    return usable[0] || "";
  }

  // Exported for tests: pulls the JSON object out of a model reply even when it
  // is wrapped in a code fence.
  function parseModelJson(text) {
    const t = String(text || "").trim();
    try {
      return JSON.parse(t);
    } catch (_) {
      const start = t.indexOf("{");
      const end = t.lastIndexOf("}");
      if (start < 0 || end <= start) throw new Error("no JSON object");
      return JSON.parse(t.slice(start, end + 1));
    }
  }
  out.parseModelJson = parseModelJson;

  async function callGemini(apiKey, body) {
    for (let attempt = 0; attempt < 2; attempt += 1) {
      if (!geminiModel) geminiModel = await pickGeminiModel(apiKey);
      if (!geminiModel) return { ok: false, status: 0 };
      let resp;
      try {
        resp = await fetch(`${GEMINI_BASE}/models/${geminiModel}:generateContent`, {
          method: "POST",
          headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
          body: JSON.stringify(body),
        });
      } catch (e) {
        console.error("assistantQuery: network error", String(e).slice(0, 200));
        return { ok: false, status: 0, model: geminiModel };
      }
      if (resp.ok) {
        const data = await resp.json();
        const parts = data?.candidates?.[0]?.content?.parts || [];
        const text = parts.filter((p) => typeof p.text === "string" && !p.thought)
          .map((p) => p.text).join("").trim();
        if (!text) {
          console.error("assistantQuery: empty reply", { model: geminiModel, finish: data?.candidates?.[0]?.finishReason });
          return { ok: false, status: 200, model: geminiModel };
        }
        return { ok: true, text, model: geminiModel };
      }
      const errText = (await resp.text()).slice(0, 300);
      console.error("assistantQuery: Gemini error", resp.status, geminiModel, errText);
      if (resp.status === 400 && /thinking/i.test(errText) && body.generationConfig?.thinkingConfig) {
        delete body.generationConfig.thinkingConfig;
        attempt -= 1;
        continue;
      }
      // Unknown or retired model: pick again once.
      if ((resp.status === 404 || resp.status === 400) && attempt === 0 && /model/i.test(errText)) {
        geminiModel = "";
        continue;
      }
      return { ok: false, status: resp.status, model: geminiModel };
    }
    return { ok: false, status: 0 };
  }

  const VOICE_FLOW_ACTIONS = new Set(["start_report", "start_review", "start_suggestion", "start_profile"]);

  // The Gemini key lives in Secret Manager (firebase functions:secrets:set GEMINI_API_KEY).
  out.assistantQuery = functions
    .runWith({ secrets: ["GEMINI_API_KEY"] })
    .https.onCall(async (data, context) => {
    if (!context.auth?.uid) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication is required.");
    }
    if (context.auth.token?.firebase?.sign_in_provider === "anonymous") {
      return { fallback: true };
    }
    const query = typeof data.query === "string" ? data.query.trim() : "";
    if (!query || query.length > 500) {
      throw new functions.https.HttpsError("invalid-argument", "Query must be 1-500 characters.");
    }
    const apiKey = configuredGeminiKey();
    if (!apiKey) {
      return { fallback: true };
    }
    if (!(await consumeAssistantQuota(context.auth.uid))) {
      return { fallback: true, limited: true };
    }

    const locale = data.locale === "en" ? "en" : "ar";
    const dialect = data.dialect === "msa" ? "msa" : "egyptian";
    const mobilityType = typeof data.mobilityType === "string"
      ? data.mobilityType.trim().slice(0, 80)
      : "";
    const prevInteractionId = typeof data.previousInteractionId === "string"
      ? data.previousInteractionId.trim().slice(0, 120)
      : "";
    const userLoc = data.userLocation &&
        typeof data.userLocation.lat === "number" &&
        typeof data.userLocation.lng === "number"
      ? { lat: data.userLocation.lat, lng: data.userLocation.lng }
      : null;
    const recentHistory = Array.isArray(data.history)
      ? data.history
          .slice(-8)
          .filter((h) => h && typeof h.text === "string")
          .map((h) => ({
            role: h.role === "model" ? "assistant" : "user",
            text: h.text.trim().slice(0, 220),
          }))
      : [];

    // Ground the answer in the published places most relevant to this question.
    const places = rankPlacesForQuery(
      await publishedPlaces(), query, userLoc, ASSISTANT_PLACES_FOR_MODEL);

    const systemPrompt = [
      locale === "en"
        ? "You are ONEWAY's smart, empathetic voice assistant for wheelchair & mobility accessibility in Egypt. Reply clearly in concise, natural English."
        : dialect === "msa"
          ? "أنت المساعد الصوتي الذكي لتطبيق وان واي (ONEWAY) لذوي الإعاقة الحركية ومستخدمي الكراسي المتحركة وكبار السن في مصر. افهم المستخدم سواء تحدث باللهجة المصرية أو العربية الفصحى، ورد دائماً باللغة العربية الفصحى البسيطة والواضحة والقصيرة (مناسبة تماماً للنطق الصوتي TTS بدون عامية أو رموز معقدة)."
          : "أنت المساعد الصوتي الذكي لتطبيق وان واي (ONEWAY) لذوي الإعاقة الحركية ومستخدمي الكراسي المتحركة وكبار السن في مصر. فيه مستخدمين مش بيعرفوا يقروا أو يكتبوا وبيعتمدوا على الصوت بس، فرد بالعامية المصرية البسيطة، بجمل قصيرة وكلمات سهلة تتنطق بوضوح، من غير رموز ولا إيموجي ولا أرقام كتير. لو حاجة مش واضحة اسأل سؤال واحد بسيط.",
      "Ground all place answers strictly in the provided places list — never invent places or fake accessibility claims. If a feature is missing/false or if fieldVerified is false, say so honestly in clear standard Arabic (مثلاً: هذا المكان مضاف وبانتظار الفحص الميداني من فريقنا).",
      // Government information is off in the app (Google Play Misleading Claims
      // policy; see lib/core/constants/feature_flags.dart). Keep this in step.
      "ONEWAY is an independent app and does not represent any government entity. Never give government information: no official hotline or emergency numbers, laws, rights, government services, cards or procedures. If asked, say briefly that the user should check the official government sources directly, and offer help with accessible places instead. In an emergency, offer the in-app SOS action, which shares the user's location with their own emergency contacts.",
      "Return ONLY one JSON object (no markdown) with these keys: reply, spokenReply (short TTS-friendly version without URLs), action (nullable), actionParams (object), placeIds (up to 4 IDs from the list), and followUpSuggestions (2-3 short natural follow-up prompts).",
      "Supported actions: navigate (actionParams.route from allowed routes + optional category), directions (first placeId), call_place (first placeId), favorite_add, favorite_remove, open_place, setting (actionParams.settingKey & settingValue), start_report, start_review, start_suggestion, start_profile.",
      "If the user wants to report a problem or barrier in a place, rate or review a place, suggest a new place, or fill in or change their profile, return start_report, start_review, start_suggestion or start_profile (put the place first in placeIds when it is clear) with one short sentence. The app then guides them step by step by voice, so do not ask for the details yourself.",
    ].join("\n");

    const contextLines = [
      `User language: ${locale}`,
      mobilityType ? `User mobility profile: ${mobilityType}` : "",
      userLoc ? `User GPS available (distances in km included per place).` : "User GPS unavailable.",
      recentHistory.length > 0 ? `Recent conversation:\n${JSON.stringify(recentHistory)}` : "",
      `Available places:\n${JSON.stringify(places)}`,
      `Current user request: ${query}`,
    ].filter(Boolean).join("\n\n");

    const turns = recentHistory.map((h) => ({
      role: h.role === "assistant" ? "model" : "user",
      parts: [{ text: h.text }],
    }));
    const result = await callGemini(apiKey, {
      systemInstruction: { parts: [{ text: systemPrompt }] },
      contents: [...turns, { role: "user", parts: [{ text: contextLines }] }],
      generationConfig: {
        responseMimeType: "application/json",
        maxOutputTokens: 700,
        temperature: 0.4,
        // Short answers for speech need little reasoning; this cuts seconds.
        thinkingConfig: { thinkingLevel: "low" },
      },
    });
    if (!result.ok) {
      await writeAuditLog({
        actorUid: context.auth.uid,
        action: "assistant_llm_error",
        targetUid: context.auth.uid,
        metadata: { status: result.status, model: result.model || "" },
      }).catch(() => {});
      return { fallback: true };
    }
    const payload = { id: null };
    let parsed = null;
    try {
      parsed = parseModelJson(result.text);
    } catch (e) {
      console.error("assistantQuery: model reply was not JSON", { model: result.model, sample: String(result.text).slice(0, 200) });
      return { fallback: true };
    }

    const rawAction = typeof parsed.action === "string" ? parsed.action.trim() : null;
    // SOS sends an emergency message, so only the app's own emergency detection
    // may start it; a question like "what is the ambulance number" must not.
    const action = rawAction && rawAction !== "SOS" &&
        (ASSISTANT_ACTIONS.has(rawAction) || VOICE_FLOW_ACTIONS.has(rawAction))
      ? rawAction
      : null;
    const rawParams = parsed.actionParams && typeof parsed.actionParams === "object"
      ? parsed.actionParams
      : {};

    // Strictly sanitize actionParams so the model cannot produce unapproved targets.
    const actionParams = {};
    if (action === "navigate" && typeof rawParams.route === "string" && ASSISTANT_ROUTES.has(rawParams.route)) {
      actionParams.route = rawParams.route;
    }
    if (typeof rawParams.category === "string" && rawParams.category.trim()) {
      actionParams.category = rawParams.category.trim().slice(0, 60);
    }
    if (action === "setting" && typeof rawParams.settingKey === "string" && ASSISTANT_SETTINGS.has(rawParams.settingKey)) {
      actionParams.settingKey = rawParams.settingKey;
      actionParams.settingValue = rawParams.settingValue;
    }

    const knownIds = new Set(places.map((p) => p.id));
    const placeIds = Array.isArray(parsed.placeIds)
      ? parsed.placeIds.filter((id) => knownIds.has(id)).slice(0, 4)
      : [];

    const followUpSuggestions = Array.isArray(parsed.followUpSuggestions)
      ? parsed.followUpSuggestions
          .filter((s) => typeof s === "string" && s.trim().length > 0)
          .map((s) => s.trim().slice(0, 80))
          .slice(0, 4)
      : [];

    const fallbackReply = locale === "en"
      ? "Sorry, I could not respond right now. Please try again."
      : "معلش، مش قادر أرد دلوقتي. جرب تاني.";

    const reply = typeof parsed.reply === "string" && parsed.reply.trim()
      ? parsed.reply.trim()
      : fallbackReply;

    const spokenReply = typeof parsed.spokenReply === "string" && parsed.spokenReply.trim()
      ? parsed.spokenReply.trim()
      : reply;

    // Safety net for the Play Misleading Claims policy: never pass official
    // government numbers through, even if the model ignores its instructions.
    // The app then answers with its local engine, which has none.
    const govNumber = /(^|[^0-9٠-٩])(123|122|180|16736|16439|16528)(?![0-9٠-٩])/;
    if ([reply, spokenReply, ...followUpSuggestions].some((t) => govNumber.test(t))) {
      return { fallback: true };
    }

    return {
      fallback: false,
      reply,
      spokenReply,
      action,
      actionParams,
      placeIds,
      followUpSuggestions,
      interactionId: typeof payload?.id === "string" ? payload.id : null,
    };
    });
  return out;
}

module.exports = { createAssistantQuery };
