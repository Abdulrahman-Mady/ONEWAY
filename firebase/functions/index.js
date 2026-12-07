const functions = require("firebase-functions");
const admin = require("firebase-admin");
const { FieldValue } = require("firebase-admin/firestore");

admin.initializeApp();

const db = admin.firestore();
// Canonical 3-role model: user (مستخدم عادي), businessOwner (صاحب مكان), admin (أدمن)
const roles = new Set(["user", "businessOwner", "admin"]);

function readLegacyConfig(section, key) {
  try {
    return functions.config()?.[section]?.[key] || "";
  } catch (_) {
    return "";
  }
}

function configuredInitialAdminEmail() {
  return (
    process.env.INITIAL_ADMIN_EMAIL ||
    readLegacyConfig("oneway", "initial_admin_email") ||
    ""
  )
    .trim()
    .toLowerCase();
}

function isSuperAdmin(context) {
  return context.auth?.token?.superAdmin === true;
}

function isAdmin(context) {
  return (
    context.auth?.token?.superAdmin === true ||
    context.auth?.token?.role === "admin" ||
    context.auth?.token?.role === "superAdmin"
  );
}

async function writeAuditLog({ actorUid, action, targetUid, metadata = {} }) {
  await db.collection("auditLogs").add({
    actor_uid: actorUid,
    action,
    target_uid: targetUid,
    metadata,
    created_at: FieldValue.serverTimestamp(),
  });
}

async function grantInitialSuperAdmin(user) {
  const configuredEmail = configuredInitialAdminEmail();
  const email = (user.email || "").trim().toLowerCase();
  if (!configuredEmail || email !== configuredEmail) return false;

  await admin.auth().setCustomUserClaims(user.uid, { superAdmin: true });
  await db.collection("users").doc(user.uid).set(
    {
      uid: user.uid,
      email: user.email || null,
      role: "superAdmin",
      updated_time: FieldValue.serverTimestamp(),
    },
    { merge: true },
  );
  await writeAuditLog({
    actorUid: user.uid,
    action: "initial_super_admin_granted",
    targetUid: user.uid,
    metadata: { source: "configured-email" },
  });
  return true;
}

// ============================================================================
// Designated-admin allowlist
// The owner designates admin emails in one Firestore document:
//   admin_config/allowed_admin_emails  ->  { emails: ["a@x.com", ...] }
// It is readable and writable only through the Admin SDK (Firestore rules
// default-deny it for clients). New registrations on a listed email become
// admin automatically; existing accounts can call claimDesignatedAdminRole.
// ============================================================================

const ALLOWLIST_DOC = "admin_config/allowed_admin_emails";

async function readAllowedAdminEmails() {
  const snap = await db.doc(ALLOWLIST_DOC).get();
  const emails = snap.exists ? snap.data().emails : null;
  if (!Array.isArray(emails)) return new Set();
  return new Set(
    emails.map((e) => String(e).trim().toLowerCase()).filter((e) => e.length > 0),
  );
}

async function grantAllowlistedAdmin(user) {
  const email = (user.email || "").trim().toLowerCase();
  if (!email) return false;
  const allowed = await readAllowedAdminEmails();
  if (!allowed.has(email)) return false;

  await admin.auth().setCustomUserClaims(user.uid, { superAdmin: false, role: "admin" });
  await db.collection("users").doc(user.uid).set(
    {
      uid: user.uid,
      email: user.email || null,
      role: "admin",
      updated_time: FieldValue.serverTimestamp(),
    },
    { merge: true },
  );
  await writeAuditLog({
    actorUid: user.uid,
    action: "allowlisted_admin_granted",
    targetUid: user.uid,
    metadata: { source: "admin-email-allowlist" },
  });
  return true;
}

// Runs for future registrations. Existing owner accounts can call
// bootstrapInitialSuperAdmin after the runtime configuration is deployed.
exports.onUserCreated = functions.auth.user().onCreate(async (user) => {
  const becameSuperAdmin = await grantInitialSuperAdmin(user);
  if (!becameSuperAdmin) {
    await grantAllowlistedAdmin(user);
  }
});

// Any signed-in user may ask; the server grants only when their email is the
// configured initial admin or is on the owner-designated allowlist. Existing
// accounts use this after their email is added to the list.
exports.claimDesignatedAdminRole = functions.https.onCall(async (_data, context) => {
  if (!context.auth?.uid || !context.auth.token.email) {
    throw new functions.https.HttpsError("unauthenticated", "Authentication is required.");
  }
  const user = await admin.auth().getUser(context.auth.uid);
  if (await grantInitialSuperAdmin(user)) {
    return { role: "superAdmin", refreshTokenRequired: true };
  }
  if (await grantAllowlistedAdmin(user)) {
    return { role: "admin", refreshTokenRequired: true };
  }
  throw new functions.https.HttpsError(
    "permission-denied",
    "This email is not designated as an administrator.",
  );
});

// Only the super admin manages the designated-admin email list.
exports.addAllowedAdminEmail = functions.https.onCall(async (data, context) => {
  if (!isSuperAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Super administrator role required.");
  }
  const email = typeof data.email === "string" ? data.email.trim().toLowerCase() : "";
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
    throw new functions.https.HttpsError("invalid-argument", "A valid email address is required.");
  }
  await db.doc(ALLOWLIST_DOC).set(
    { emails: FieldValue.arrayUnion(email) },
    { merge: true },
  );
  await writeAuditLog({
    actorUid: context.auth.uid,
    action: "admin_email_allowlisted",
    targetUid: context.auth.uid,
    metadata: { email },
  });
  return { email };
});

exports.removeAllowedAdminEmail = functions.https.onCall(async (data, context) => {
  if (!isSuperAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Super administrator role required.");
  }
  const email = typeof data.email === "string" ? data.email.trim().toLowerCase() : "";
  if (!email) {
    throw new functions.https.HttpsError("invalid-argument", "Email is required.");
  }
  await db.doc(ALLOWLIST_DOC).set(
    { emails: FieldValue.arrayRemove(email) },
    { merge: true },
  );
  await writeAuditLog({
    actorUid: context.auth.uid,
    action: "admin_email_removed_from_allowlist",
    targetUid: context.auth.uid,
    metadata: { email },
  });
  return { email };
});

exports.listAllowedAdminEmails = functions.https.onCall(async (_data, context) => {
  if (!isSuperAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Super administrator role required.");
  }
  return { emails: Array.from(await readAllowedAdminEmails()).sort() };
});

// Allows only the configured account to bootstrap its own claim. No arbitrary
// email or UID is accepted from the client.
exports.bootstrapInitialSuperAdmin = functions.https.onCall(
  async (_data, context) => {
    if (!context.auth?.uid || !context.auth.token.email) {
      throw new functions.https.HttpsError("unauthenticated", "Authentication is required.");
    }
    const configuredEmail = configuredInitialAdminEmail();
    if (!configuredEmail || context.auth.token.email.toLowerCase() !== configuredEmail) {
      throw new functions.https.HttpsError("permission-denied", "This account is not the configured initial administrator.");
    }
    const user = await admin.auth().getUser(context.auth.uid);
    const assigned = await grantInitialSuperAdmin(user);
    if (!assigned) {
      throw new functions.https.HttpsError("failed-precondition", "Initial administrator configuration is missing or does not match this account.");
    }
    return { role: "superAdmin", refreshTokenRequired: true };
  },
);

// Super admins can grant operational roles, but can never grant another
// super-admin from the client. Every change is logged server-side.
exports.setUserRole = functions.https.onCall(async (data, context) => {
  if (!isSuperAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Super administrator role required.");
  }
  const uid = typeof data.uid === "string" ? data.uid.trim() : "";
  const role = typeof data.role === "string" ? data.role.trim() : "";
  if (!uid || !roles.has(role)) {
    throw new functions.https.HttpsError("invalid-argument", "A valid UID and role are required.");
  }
  const target = await admin.auth().getUser(uid);
  await admin.auth().setCustomUserClaims(uid, {
    ...(target.customClaims || {}),
    // The callable never grants super-admin. Explicitly remove an old claim
    // when an operational role is assigned.
    superAdmin: false,
    role,
  });
  await db.collection("users").doc(uid).set(
    {
      uid,
      role,
      updated_time: FieldValue.serverTimestamp(),
    },
    { merge: true },
  );
  await writeAuditLog({
    actorUid: context.auth.uid,
    action: "role_changed",
    targetUid: uid,
    metadata: { role },
  });
  return { uid, role, refreshTokenRequired: true };
});

// Admin/moderator can approve business application
exports.approveBusinessApplication = functions.https.onCall(async (data, context) => {
  if (!isAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Administrator role required.");
  }
  const businessId = typeof data.businessId === "string" ? data.businessId.trim() : "";
  const adminNotes = typeof data.adminNotes === "string" ? data.adminNotes.trim() : "";
  if (!businessId) {
    throw new functions.https.HttpsError("invalid-argument", "Business ID is required.");
  }

  const businessRef = db.collection("businesses").doc(businessId);
  const businessDoc = await businessRef.get();
  if (!businessDoc.exists) {
    throw new functions.https.HttpsError("not-found", "Business application not found.");
  }

  const businessData = businessDoc.data();
  const ownerUid = businessData.ownerId;

  // Update business status to active
  await businessRef.update({
    status: "active",
    approved_at: FieldValue.serverTimestamp(),
    admin_notes: adminNotes,
    updated_at: FieldValue.serverTimestamp(),
  });

  // Update user role to businessOwner
  await admin.auth().setCustomUserClaims(ownerUid, {
    role: "businessOwner",
  });
  await db.collection("users").doc(ownerUid).set(
    {
      uid: ownerUid,
      role: "businessOwner",
      business_application_id: businessId,
      business_application_status: "approved",
      updated_time: FieldValue.serverTimestamp(),
    },
    { merge: true },
  );

  // Notify owner
  await db.collection("notifications").add({
    userId: ownerUid,
    title: "تم قبول طلب تسجيلك!",
    body: `تم قبول طلب تسجيل "${businessData.business_name}" وأصبحت منشأتك موثقة على OneWay.`,
    type: "business_approved",
    business_id: businessId,
    is_read: false,
    created_at: FieldValue.serverTimestamp(),
  });

  await writeAuditLog({
    actorUid: context.auth.uid,
    action: "business_approved",
    targetUid: ownerUid,
    metadata: { businessId, businessName: businessData.business_name },
  });

  return { success: true, businessId, ownerUid };
});

// Admin/moderator can reject business application
exports.rejectBusinessApplication = functions.https.onCall(async (data, context) => {
  if (!isAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Administrator role required.");
  }
  const businessId = typeof data.businessId === "string" ? data.businessId.trim() : "";
  const rejectionReason = typeof data.rejectionReason === "string" ? data.rejectionReason.trim() : "";
  if (!businessId) {
    throw new functions.https.HttpsError("invalid-argument", "Business ID is required.");
  }
  if (!rejectionReason) {
    throw new functions.https.HttpsError("invalid-argument", "Rejection reason is required.");
  }

  const businessRef = db.collection("businesses").doc(businessId);
  const businessDoc = await businessRef.get();
  if (!businessDoc.exists) {
    throw new functions.https.HttpsError("not-found", "Business application not found.");
  }

  const businessData = businessDoc.data();
  const ownerUid = businessData.ownerId;

  // Update business status to rejected
  await businessRef.update({
    status: "rejected",
    rejected_at: FieldValue.serverTimestamp(),
    rejection_reason: rejectionReason,
    updated_at: FieldValue.serverTimestamp(),
  });

  // Update user role back to user (if they were businessOwner)
  await admin.auth().setCustomUserClaims(ownerUid, {
    role: "user",
  });
  await db.collection("users").doc(ownerUid).set(
    {
      uid: ownerUid,
      role: "user",
      business_application_status: "rejected",
      updated_time: FieldValue.serverTimestamp(),
    },
    { merge: true },
  );

  // Notify owner
  await db.collection("notifications").add({
    userId: ownerUid,
    title: "تم رفض طلب التسجيل",
    body: `تم رفض طلب تسجيل "${businessData.business_name}". السبب: ${rejectionReason}`,
    type: "business_rejected",
    business_id: businessId,
    is_read: false,
    created_at: FieldValue.serverTimestamp(),
  });

  await writeAuditLog({
    actorUid: context.auth.uid,
    action: "business_rejected",
    targetUid: ownerUid,
    metadata: { businessId, businessName: businessData.business_name, rejectionReason },
  });

  return { success: true, businessId, ownerUid };
});

// Admin can suspend business
exports.suspendBusiness = functions.https.onCall(async (data, context) => {
  if (!isAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Administrator role required.");
  }
  const businessId = typeof data.businessId === "string" ? data.businessId.trim() : "";
  const suspensionReason = typeof data.suspensionReason === "string" ? data.suspensionReason.trim() : "";
  if (!businessId) {
    throw new functions.https.HttpsError("invalid-argument", "Business ID is required.");
  }

  const businessRef = db.collection("businesses").doc(businessId);
  const businessDoc = await businessRef.get();
  if (!businessDoc.exists) {
    throw new functions.https.HttpsError("not-found", "Business not found.");
  }

  const businessData = businessDoc.data();
  const ownerUid = businessData.ownerId;

  // Update business status to suspended
  await businessRef.update({
    status: "suspended",
    suspended_at: FieldValue.serverTimestamp(),
    suspension_reason: suspensionReason,
    updated_at: FieldValue.serverTimestamp(),
  });

  // Notify owner
  await db.collection("notifications").add({
    userId: ownerUid,
    title: "تم تعليق الحساب",
    body: `تم تعليق منشأتك "${businessData.business_name}". السبب: ${suspensionReason}`,
    type: "business_suspended",
    business_id: businessId,
    is_read: false,
    created_at: FieldValue.serverTimestamp(),
  });

  await writeAuditLog({
    actorUid: context.auth.uid,
    action: "business_suspended",
    targetUid: ownerUid,
    metadata: { businessId, businessName: businessData.business_name, suspensionReason },
  });

  return { success: true, businessId, ownerUid };
});

// Admin can set user role (alias for setUserRole with admin check)
exports.setUserRoleByAdmin = functions.https.onCall(async (data, context) => {
  if (!isAdmin(context)) {
    throw new functions.https.HttpsError("permission-denied", "Administrator role required.");
  }
  const uid = typeof data.uid === "string" ? data.uid.trim() : "";
  const role = typeof data.role === "string" ? data.role.trim() : "";
  if (!uid || !roles.has(role)) {
    throw new functions.https.HttpsError("invalid-argument", "A valid UID and role are required.");
  }

  const target = await admin.auth().getUser(uid);
  await admin.auth().setCustomUserClaims(uid, {
    ...(target.customClaims || {}),
    superAdmin: false,
    role,
  });
  await db.collection("users").doc(uid).set(
    {
      uid,
      role,
      updated_time: FieldValue.serverTimestamp(),
    },
    { merge: true },
  );
  await writeAuditLog({
    actorUid: context.auth.uid,
    action: "role_changed_by_admin",
    targetUid: uid,
    metadata: { role },
  });
  return { uid, role, refreshTokenRequired: true };
});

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
    fieldVerified: Boolean(p.verification_evidence && String(p.verification_evidence).trim()),
    features: p.accessibility_features || {},
  }));
}
exports.rankPlacesForQuery = rankPlacesForQuery;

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
exports.parseModelJson = parseModelJson;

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
exports.assistantQuery = functions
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

exports.onUserDeleted = functions.auth.user().onDelete(async (user) => {
  const uid = user.uid;
  const cols = ["favorites", "notifications", "emergencyContacts"];
  for (const col of cols) {
    const snap = await db.collection(col).where("userId", "==", uid).get();
    if (!snap.empty) {
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
    }
  }
  await db.collection("users").doc(uid).delete().catch(() => {});
  await writeAuditLog({
    actorUid: uid,
    action: "auth_user_deleted_and_purged",
    targetUid: uid,
  });
});

// Atomic account & personal data deletion callable (avoids partial client scrub on requires-recent-login)
exports.deleteMyAccount = functions.https.onCall(async (_data, context) => {
  if (!context.auth?.uid) {
    throw new functions.https.HttpsError("unauthenticated", "Authentication is required.");
  }
  const uid = context.auth.uid;
  const cols = ["favorites", "notifications", "emergencyContacts"];
  for (const col of cols) {
    const snap = await db.collection(col).where("userId", "==", uid).get();
    if (!snap.empty) {
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
    }
  }
  // The user's own block list and the reports they filed.
  for (const [col, field] of [["userBlocks", "blocker_id"], ["contentReports", "reporter_id"]]) {
    const snap = await db.collection(col).where(field, "==", uid).get();
    if (!snap.empty) {
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
    }
  }
  await db.collection("users").doc(uid).delete().catch(() => {});
  await db.collection("assistantUsage").doc(uid).delete().catch(() => {});
  await admin.auth().deleteUser(uid);
  await writeAuditLog({
    actorUid: uid,
    action: "self_account_deleted",
    targetUid: uid,
  });
  return { success: true, deleted: true };
});

// Automatically aggregate community review ratings onto places/{placeId}
exports.onReviewWritten = functions.firestore
  .document("reviews/{reviewId}")
  .onWrite(async (change) => {
    const after = change.after.exists ? change.after.data() : null;
    const before = change.before.exists ? change.before.data() : null;
    const placeId = (after?.place_id || before?.place_id || "").trim();
    if (!placeId) return null;

    const snap = await db
      .collection("reviews")
      .where("place_id", "==", placeId)
      .where("status", "==", "published")
      .get();

    let count = 0;
    let total = 0;
    snap.docs.forEach((d) => {
      const r = Number(d.data()?.rating);
      if (!Number.isNaN(r) && r >= 1 && r <= 5) {
        total += r;
        count += 1;
      }
    });
    const avg = count > 0 ? Number((total / count).toFixed(2)) : 0;
    await db.collection("places").doc(placeId).update({
      rating: avg,
      review_count: count,
      updated_at: FieldValue.serverTimestamp(),
    }).catch(() => {});
    return null;
  });

// Trigger: Grant Place Owner role & link business_application_id immediately when a venue is uploaded
exports.onBusinessCreated = functions.firestore
  .document("businesses/{businessId}")
  .onCreate(async (snap, context) => {
    const data = snap.data() || {};
    const ownerUid = typeof data.ownerId === "string" ? data.ownerId.trim() : "";
    if (!ownerUid) return null;

    const userRef = db.collection("users").doc(ownerUid);
    const userSnap = await userRef.get();
    const existingRole = userSnap.exists ? userSnap.data()?.role : "user";
    const isAdminAccount =
      existingRole === "admin" || existingRole === "superAdmin";

    if (!isAdminAccount) {
      const target = await admin.auth().getUser(ownerUid).catch(() => null);
      if (target) {
        await admin.auth().setCustomUserClaims(ownerUid, {
          ...(target.customClaims || {}),
          role: "businessOwner",
        });
      }
    }

    await userRef.set(
      {
        ...(isAdminAccount ? {} : { role: "businessOwner" }),
        business_application_id: context.params.businessId,
        business_application_status: data.status === "active" ? "approved" : "pending",
        has_uploaded_place: true,
        updated_time: FieldValue.serverTimestamp(),
      },
      { merge: true },
    );
    return null;
  });

// Trigger: When business status changes to active, update user role & status
exports.onBusinessStatusChange = functions.firestore
  .document("businesses/{businessId}")
  .onUpdate(async (change, context) => {
    const before = change.before.data();
    const after = change.after.data();

    if (before.status !== after.status && after.status === "active") {
      const ownerUid = after.ownerId;
      if (ownerUid) {
        const userRef = db.collection("users").doc(ownerUid);
        const userSnap = await userRef.get();
        const existingRole = userSnap.exists ? userSnap.data()?.role : "user";
        const isAdminAccount =
          existingRole === "admin" || existingRole === "superAdmin";

        if (!isAdminAccount) {
          const target = await admin.auth().getUser(ownerUid).catch(() => null);
          await admin.auth().setCustomUserClaims(ownerUid, {
            ...(target?.customClaims || {}),
            role: "businessOwner",
          });
        }
        await userRef.set(
          {
            ...(isAdminAccount ? {} : { role: "businessOwner" }),
            business_application_id: context.params.businessId,
            business_application_status: "approved",
            has_uploaded_place: true,
            updated_time: FieldValue.serverTimestamp(),
          },
          { merge: true },
        );
      }
    }
  });

// Trigger: Send a real FCM push notification (works even when app is closed)
// whenever a new notification document is created for a user.
exports.onNotificationCreated = functions.firestore
  .document("notifications/{notificationId}")
  .onCreate(async (snap, context) => {
    const data = snap.data();
    const userId = typeof data?.userId === "string" ? data.userId.trim() : "";
    if (!userId) return null;

    const userSnap = await db.collection("users").doc(userId).get();
    if (!userSnap.exists) return null;

    const rawTokens = userSnap.data()?.fcm_tokens;
    const tokens = Array.isArray(rawTokens)
      ? rawTokens.filter((t) => typeof t === "string" && t.trim().length > 0)
      : [];
    if (tokens.length === 0) return null;

    const title = typeof data.title === "string" && data.title.trim()
      ? data.title.trim()
      : "ONEWAY";
    const body = typeof data.body === "string" ? data.body.trim() : "";

    const response = await admin.messaging().sendEachForMulticast({
      tokens,
      notification: { title, body },
      data: {
        notificationId: context.params.notificationId,
        type: typeof data.type === "string" ? data.type : "general",
        route: "/notifications",
      },
      android: {
        priority: "high",
        notification: {
          channelId: "oneway_alerts",
          sound: "default",
        },
      },
      apns: {
        payload: {
          aps: {
            sound: "default",
          },
        },
      },
    });

    // Automatically prune stale / unregistered device tokens
    const invalidTokens = [];
    response.responses.forEach((res, idx) => {
      if (!res.success) {
        const code = res.error?.code || "";
        if (
          code === "messaging/registration-token-not-registered" ||
          code === "messaging/invalid-registration-token"
        ) {
          invalidTokens.push(tokens[idx]);
        }
      }
    });
    if (invalidTokens.length > 0) {
      await db.collection("users").doc(userId).update({
        fcm_tokens: FieldValue.arrayRemove(...invalidTokens),
      });
    }
    return null;
  });
