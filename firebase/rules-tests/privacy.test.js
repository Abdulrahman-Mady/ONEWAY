// Firestore rules: reporter details of public reports, reviews (Batch 4).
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
const user = (uid, role) => ({ uid, role, email: `${uid}@example.org`, created_time: ts() });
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
    await db.doc("users/reporter").set(user("reporter", "user"));
    await db.doc("users/other").set(user("other", "user"));
    await db.doc("users/mod").set(user("mod", "moderator"));
    await db.doc("places/p1").set({
      name: "مكان", category: "مطاعم", verification_status: "verified", created_at: ts(),
    });
    // A verified report after the server moved the reporter details.
    await db.doc("accessibilityReports/r1").set({
      place_id: "p1", createdBy: "reporter", status: "verified",
      description: "المنحدر مكسور", problemCategory: "منحدر", created_at: ts(),
    });
    await db.doc("accessibilityReports/r1/private/reporter").set({
      user_name: "سارة", location: geo(30.04, 31.21),
    });
  });
});

test("anyone can still read the public barrier warning", async () => {
  await assertSucceeds(env.unauthenticatedContext().firestore().doc("accessibilityReports/r1").get());
});

test("reporter details are readable by the reporter and staff only", async () => {
  await assertSucceeds(as("reporter").doc("accessibilityReports/r1/private/reporter").get());
  await assertSucceeds(as("mod").doc("accessibilityReports/r1/private/reporter").get());
  await assertFails(as("other").doc("accessibilityReports/r1/private/reporter").get());
  await assertFails(env.unauthenticatedContext().firestore()
    .doc("accessibilityReports/r1/private/reporter").get());
});

test("nobody writes reporter details from the app", async () => {
  await assertFails(as("reporter").doc("accessibilityReports/r1/private/reporter").set({ user_name: "x" }));
  await assertFails(as("mod").doc("accessibilityReports/r1/private/reporter").delete());
});

test("reviews only for places that exist", async () => {
  const review = (placeId) => ({
    place_id: placeId, createdBy: "reporter", user_name: "سارة",
    rating: 4, comment: "مدخل ممتاز", status: "published", created_at: ts(),
  });
  await assertSucceeds(as("reporter").collection("reviews").add(review("p1")));
  await assertFails(as("reporter").collection("reviews").add(review("no_such_place")));
});

test("the app's one-review-per-place id works for create and edit", async () => {
  const db = as("reporter");
  const ref = db.doc("reviews/p1_reporter");
  await assertSucceeds(ref.set({
    place_id: "p1", createdBy: "reporter", user_name: "سارة",
    rating: 3, comment: "كويس", status: "published", created_at: ts(),
  }));
  await assertSucceeds(ref.update({ rating: 5, comment: "ممتاز بعد التجديد", updated_at: ts() }));
  // ReviewService.submit relies on this: creating the same review again, as
  // the app does (created_at = server time), is refused, so the app falls
  // back to updating it.
  await assertFails(ref.set({
    place_id: "p1", createdBy: "reporter", user_name: "سارة",
    rating: 1, comment: "مرة تانية", status: "published",
    created_at: firebase.firestore.FieldValue.serverTimestamp(),
  }));
});

test("users can report an AI assistant answer; it needs the answer text", async () => {
  const report = (extra = {}) => ({
    reporter_id: "reporter", target_type: "aiResponse", target_id: "m_12",
    target_owner_id: "", reason: "offensive", status: "open",
    content_snapshot: "رد غير لائق", created_at: firebase.firestore.FieldValue.serverTimestamp(),
    ...extra,
  });
  await assertSucceeds(as("reporter").collection("contentReports").add(report()));
  await assertFails(as("reporter").collection("contentReports").add(report({ content_snapshot: "" })));
  await assertFails(as("reporter").collection("contentReports").add(report({ target_owner_id: "other" })));
});
