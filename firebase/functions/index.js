const functions = require("firebase-functions");
const admin = require("firebase-admin");
const { FieldValue } = require("firebase-admin/firestore");
const {
  extractPlaceIdFromRequest,
  renderPlaceShareHtml,
  renderNotFoundHtml,
} = require("./place_share_page");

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

// Removed on 2026-12-08 (audit SEC-02/SEC-03) and deleted from production:
// approveBusinessApplication, rejectBusinessApplication, setUserRoleByAdmin
// and onBusinessCreated. The admin dashboard approves and rejects businesses
// with one atomic Firestore batch, role changes go through users/{uid}.role
// (limited by firestore.rules) and onUserRoleChanged keeps claims in step.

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

// ============================================================================
// OneWay Live AI Assistant (Gemini Live API via Ephemeral Tokens)
// Issues single-use, short-lived ephemeral tokens so the Flutter app connects
// directly to Gemini Live BidiGenerateContentConstrained without exposing
// GEMINI_API_KEY. Enforces authentication, daily session quotas, RBAC role
// resolution, and audit logging (no audio is ever persisted).
// ============================================================================
const { createLiveAssistantSessionHandler } = require("./live_assistant");

exports.createLiveAssistantSession = createLiveAssistantSessionHandler({
  functions,
  db,
  FieldValue,
  readLegacyConfig,
  writeAuditLog,
});

// Text assistant used by installed 1.0.6 apps. Keep it exported: a functions
// deploy deletes every deployed function that index.js no longer exports.
const { createAssistantQuery } = require("./assistant_query");

exports.assistantQuery = createAssistantQuery({
  functions,
  db,
  FieldValue,
  readLegacyConfig,
  writeAuditLog,
}).assistantQuery;

// Keeps role claims in step with users/{uid}.role (audit SEC-03).
const { createRoleClaimsSync } = require("./role_claims");

exports.onUserRoleChanged = createRoleClaimsSync({ functions, admin, writeAuditLog });

// "Visited by ONEWAY" field visits: recorded and revoked only here (BIZ-01).
const { createFieldVisitFunctions } = require("./field_visits");
const fieldVisitFunctions = createFieldVisitFunctions({ functions, db, FieldValue, writeAuditLog });

exports.recordFieldVisit = fieldVisitFunctions.recordFieldVisit;
exports.revokeFieldVisit = fieldVisitFunctions.revokeFieldVisit;

// Personal data (audit PRIV-01 / PRIV-02): see privacy.js.
const {
  purgeUserData,
  needsScrub,
  scrubVerifiedReport,
  scrubAllVerifiedReports,
} = require("./privacy");
const { aggregateRatings } = require("./reviews");

function defaultBucket() {
  try {
    return admin.storage().bucket();
  } catch (_) {
    return null;
  }
}

// Also runs when an account is deleted from the console; repeating the purge
// after deleteMyAccount is harmless.
exports.onUserDeleted = functions.auth.user().onDelete(async (user) => {
  const uid = user.uid;
  const counts = await purgeUserData({ db, FieldValue, bucket: defaultBucket(), uid });
  await writeAuditLog({
    actorUid: uid,
    action: "auth_user_deleted_and_purged",
    targetUid: uid,
    metadata: counts,
  });
});

// Account & personal data deletion requested from the app.
exports.deleteMyAccount = functions.https.onCall(async (_data, context) => {
  if (!context.auth?.uid) {
    throw new functions.https.HttpsError("unauthenticated", "Authentication is required.");
  }
  const uid = context.auth.uid;
  const counts = await purgeUserData({ db, FieldValue, bucket: defaultBucket(), uid });
  await admin.auth().deleteUser(uid);
  await writeAuditLog({
    actorUid: uid,
    action: "self_account_deleted",
    targetUid: uid,
    metadata: counts,
  });
  return { success: true, deleted: true };
});

// A report becomes public when verified: move the reporter's details out of
// the public document first (PRIV-02).
exports.onAccessibilityReportWritten = functions.firestore
  .document("accessibilityReports/{reportId}")
  .onWrite(async (change) => {
    if (!change.after.exists || !needsScrub(change.after.data())) return null;
    await scrubVerifiedReport(db, FieldValue, change.after.ref);
    return null;
  });

// Safety net and one-time backfill for reports verified before the trigger.
exports.scrubPublicReportsDaily = functions.pubsub
  .schedule("every 24 hours")
  .onRun(async () => {
    const scrubbed = await scrubAllVerifiedReports(db, FieldValue);
    if (scrubbed > 0) {
      functions.logger.info("Moved reporter details out of public reports", { scrubbed });
    }
    return null;
  });

// Aggregate community review ratings onto places/{placeId}; one person
// counts once per place (SEC-07, reviews.js).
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

    const { average, count } = aggregateRatings(
      snap.docs.map((d) => ({ id: d.id, data: d.data() })),
    );
    await db.collection("places").doc(placeId).update({
      rating: average,
      review_count: count,
      updated_at: FieldValue.serverTimestamp(),
    }).catch(() => {});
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

// Public deep-link landing & WhatsApp OpenGraph preview endpoint for shared
// place cards (`https://onewayegypt.org/place/<placeId>`). Only serves
// published/verified places matching Firestore's visibility policy, and never
// exposes private user or owner identifiers.
exports.placeSharePage = functions.https.onRequest(async (req, res) => {
  if (req.method !== "GET" && req.method !== "HEAD") {
    res.status(405).send("Method Not Allowed");
    return;
  }

  res.set("X-Content-Type-Options", "nosniff");
  res.set("Referrer-Policy", "strict-origin-when-cross-origin");

  const placeId = extractPlaceIdFromRequest(req);
  if (!placeId) {
    res.set("Cache-Control", "public, max-age=60");
    res.status(404).type("html").send(renderNotFoundHtml());
    return;
  }

  try {
    const snap = await db.collection("places").doc(placeId).get();
    if (!snap.exists) {
      res.set("Cache-Control", "public, max-age=60");
      res.status(404).type("html").send(renderNotFoundHtml());
      return;
    }

    const data = snap.data() || {};
    if (data.verification_status !== "verified") {
      res.set("Cache-Control", "public, max-age=60");
      res.status(404).type("html").send(renderNotFoundHtml());
      return;
    }

    const html = renderPlaceShareHtml({ placeId, place: data });
    res.set("Cache-Control", "public, max-age=300, s-maxage=600");
    res.status(200).type("html").send(html);
  } catch (err) {
    functions.logger.error("placeSharePage failed", { placeId, error: String(err) });
    res.set("Cache-Control", "no-store");
    res.status(500).type("html").send(renderNotFoundHtml());
  }
});
