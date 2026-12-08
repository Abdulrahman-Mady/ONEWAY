// Firestore rules: role helpers (isAdmin / isModerator) keep their meaning,
// and everyday profile writes stay inside the 1,000-expression budget.
//
// Run from firebase/:  npm --prefix rules-tests test
const { test, before, after, beforeEach } = require("node:test");
const fs = require("node:fs");
const path = require("node:path");
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require("@firebase/rules-unit-testing");
const firebase = require("firebase/compat/app");

let env;
const ts = () => firebase.firestore.Timestamp.fromDate(new Date("2026-12-01T10:00:00Z"));
const geo = (lat, lng) => new firebase.firestore.GeoPoint(lat, lng);

function user(uid, role) {
  return {
    uid, role, email: `${uid}@example.org`, display_name: uid,
    phone_number: "+201000000000", gender: "ذكر", birth_date: ts(),
    address: "شارع التحرير", governorate: "الجيزة", mobility_type: "كرسي متحرك",
    access_needs: ["مدخل بدون سلالم", "حمام مهيأ"], profile_completed: true,
    email_verified: true, phone_verified: false,
    fcm_tokens: ["token-a", "token-b"], created_time: ts(), updated_time: ts(),
  };
}

const place = (status) => ({
  name: "مكان", category: "مطاعم", verification_status: status,
  location: geo(30.04, 31.21), created_at: ts(),
});

const as = (uid, claims = {}) =>
  env.authenticatedContext(uid, { email: `${uid}@example.org`, email_verified: true, ...claims }).firestore();

before(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-oneway",
    firestore: {
      rules: fs.readFileSync(process.env.RULES_FILE || path.join(__dirname, "..", "firestore.rules"), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
  });
});

after(async () => {
  await env.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    for (const [uid, role] of [
      ["plain", "user"], ["mod", "moderator"], ["adm", "admin"],
      ["sup", "superAdmin"], ["claimed", "user"],
    ]) {
      await db.doc(`users/${uid}`).set(user(uid, role));
    }
    await db.doc("places/draft").set(place("pending"));
  });
});

test("plain user: no staff access", async () => {
  await assertFails(as("plain").doc("places/draft").get());
  await assertFails(as("plain").doc("users/mod").get());
  await assertFails(as("plain").collection("places").add(place("verified")));
});

test("moderator (users doc role): moderates, but is not an admin", async () => {
  await assertSucceeds(as("mod").doc("places/draft").get());
  await assertFails(as("mod").collection("places").add(place("verified")));
  await assertFails(as("mod").doc("users/plain").get());
});

test("admin (users doc role): admin access", async () => {
  await assertSucceeds(as("adm").doc("places/draft").get());
  await assertSucceeds(as("adm").doc("users/plain").get());
  await assertSucceeds(as("adm").collection("places").add(place("verified")));
});

test("superAdmin (users doc role): admin access", async () => {
  await assertSucceeds(as("sup").collection("places").add(place("verified")));
});

test("admin via custom claims only (users doc says user)", async () => {
  await assertSucceeds(as("claimed", { role: "admin" }).collection("places").add(place("verified")));
  await assertSucceeds(as("claimed", { superAdmin: true }).collection("places").add(place("verified")));
  await assertSucceeds(as("claimed", { role: "moderator" }).doc("places/draft").get());
  await assertFails(as("claimed", { role: "moderator" }).collection("places").add(place("verified")));
});

test("anonymous sign-in is blocked even with a staff users doc", async () => {
  const anonAdmin = env.authenticatedContext("adm", {
    firebase: { sign_in_provider: "anonymous" },
  }).firestore();
  await assertFails(anonAdmin.doc("places/draft").get());
});

test("user can update their own complete profile (budget check)", async () => {
  await assertSucceeds(as("plain").doc("users/plain").update({
    display_name: "اسم جديد", address: "عنوان جديد", governorate: "القاهرة",
    access_needs: ["مدخل بدون سلالم"], fcm_tokens: ["token-c"], updated_time: ts(),
  }));
});

test("user cannot make themselves admin", async () => {
  await assertFails(as("plain").doc("users/plain").update({ role: "admin" }));
});

test("admin can suspend a user; admin cannot touch a superAdmin", async () => {
  await assertSucceeds(as("adm").doc("users/plain").update({
    suspended: true, suspension_reason: "spam", updated_time: ts(),
  }));
  await assertFails(as("adm").doc("users/sup").update({ role: "user" }));
});

// Audit SEC-02: a regular admin manages regular accounts only.
test("admin can switch a regular account between user and businessOwner", async () => {
  await assertSucceeds(as("adm").doc("users/plain").update({ role: "businessOwner", updated_time: ts() }));
  await assertSucceeds(as("adm").doc("users/plain").update({ role: "user", updated_time: ts() }));
});

test("admin cannot grant admin or superAdmin", async () => {
  await assertFails(as("adm").doc("users/plain").update({ role: "admin" }));
  await assertFails(as("adm").doc("users/plain").update({ role: "superAdmin" }));
});

test("admin cannot demote, suspend or delete other staff", async () => {
  await env.withSecurityRulesDisabled((c) =>
    c.firestore().doc("users/adm2").set(user("adm2", "admin")));
  await assertFails(as("adm").doc("users/adm2").update({ role: "user" }));
  await assertFails(as("adm").doc("users/adm2").update({ suspended: true }));
  await assertFails(as("adm").doc("users/mod").update({ role: "user" }));
  await assertFails(as("adm").doc("users/adm2").delete());
  await assertFails(as("adm").doc("users/sup").delete());
  await assertSucceeds(as("adm").doc("users/plain").delete());
});

test("superAdmin manages staff roles", async () => {
  await env.withSecurityRulesDisabled((c) =>
    c.firestore().doc("users/adm2").set(user("adm2", "admin")));
  await assertSucceeds(as("sup").doc("users/plain").update({ role: "admin", updated_time: ts() }));
  await assertSucceeds(as("sup").doc("users/adm2").update({ role: "user", updated_time: ts() }));
});

test("admin approval writes on the owner's profile are allowed (app payload)", async () => {
  await assertSucceeds(as("adm").doc("users/plain").update({
    role: "businessOwner", business_application_status: "active",
    has_uploaded_place: true, updated_time: ts(),
  }));
});
