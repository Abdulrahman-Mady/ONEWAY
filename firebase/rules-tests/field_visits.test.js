// Firestore rules: "Visited by ONEWAY" field visits (audit BIZ-01).
// Visits and the place's visit pointer are written only by Cloud Functions.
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
const ts = (iso = "2026-12-01T10:00:00Z") => firebase.firestore.Timestamp.fromDate(new Date(iso));
const geo = (lat, lng) => new firebase.firestore.GeoPoint(lat, lng);

const user = (uid, role) => ({
  uid, role, email: `${uid}@example.org`, display_name: uid, created_time: ts(),
});

const place = (extra = {}) => ({
  name: "مكتبة", category: "ثقافة", verification_status: "verified",
  location: geo(30.04, 31.21), accessibility_features: { ramp: true },
  verification_evidence: "", verified_by: "admin@example.org",
  last_verified_at: ts(), created_at: ts(), updated_at: ts(),
  ...extra,
});

const as = (uid) =>
  env.authenticatedContext(uid, { email: `${uid}@example.org`, email_verified: true }).firestore();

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
    await db.doc("users/adm").set(user("adm", "admin"));
    await db.doc("users/mod").set(user("mod", "moderator"));
    await db.doc("users/plain").set(user("plain", "user"));
    await db.doc("places/visited").set(place({
      field_visit_id: "visit_1", field_visit_at: ts("2026-11-20T12:00:00Z"),
      verification_evidence: "تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-11-20",
      last_verified_at: ts("2026-11-20T12:00:00Z"),
    }));
    await db.doc("places/legacy").set(place({
      verification_evidence: "تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-11-01",
    }));
    await db.doc("fieldVisits/visit_1").set({
      place_id: "visited", inspector_uid: "adm", visited_at: ts("2026-11-20T12:00:00Z"),
      checklist: { ramp: true }, status: "active", source: "field",
    });
  });
});

test("nobody writes field visits from the app, admins included", async () => {
  await assertFails(as("adm").collection("fieldVisits").add({
    place_id: "legacy", inspector_uid: "adm", status: "active",
  }));
  await assertFails(as("adm").doc("fieldVisits/visit_1").update({ status: "revoked" }));
  await assertFails(as("adm").doc("fieldVisits/visit_1").delete());
});

test("staff can read field visits; regular users cannot", async () => {
  await assertSucceeds(as("adm").doc("fieldVisits/visit_1").get());
  await assertSucceeds(as("mod").doc("fieldVisits/visit_1").get());
  await assertFails(as("plain").doc("fieldVisits/visit_1").get());
});

test("admins cannot set or move the visit pointer of a place", async () => {
  await assertFails(as("adm").doc("places/legacy").update({
    field_visit_id: "fake", field_visit_at: ts(),
  }));
  await assertFails(as("adm").doc("places/visited").update({ field_visit_at: ts("2026-12-07T12:00:00Z") }));
  await assertFails(as("adm").collection("places").add(place({ field_visit_id: "fake" })));
});

test("on a visited place, the app cannot rewrite the evidence or its date", async () => {
  await assertFails(as("adm").doc("places/visited").update({ verification_evidence: "" }));
  await assertFails(as("adm").doc("places/visited").update({ last_verified_at: ts("2026-12-08T09:00:00Z") }));
});

test("admins still edit other fields of a visited place", async () => {
  await assertSucceeds(as("adm").doc("places/visited").update({
    name: "مكتبة القاهرة", phone_number: "+20 2 1111 2222", updated_at: ts(),
  }));
});

test("places without a recorded visit keep the 1.0.6 admin behaviour", async () => {
  await assertSucceeds(as("adm").doc("places/legacy").update({
    verification_evidence: "", last_verified_at: ts("2026-12-08T09:00:00Z"),
  }));
});

test("published visited places stay publicly readable", async () => {
  await assertSucceeds(env.unauthenticatedContext().firestore().doc("places/visited").get());
});
