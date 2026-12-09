// Firestore rules: who may read and edit a place (audit finding SEC-01).
// Documents are full and real-shaped on purpose: Firestore stops evaluating a
// request after 1,000 expressions and then denies it, which only shows up with
// complete documents.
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

const OWNER = "owner_uid";
const ATTACKER = "attacker_uid";
const ADMIN = "admin_uid";
const BIZ = "biz_owner_auto_id";
const PLACE = "place_linked";
const VICTIM = "place_victim";
const DRAFT = "place_draft";

const ts = () => firebase.firestore.Timestamp.fromDate(new Date("2026-12-01T10:00:00Z"));
const geo = (lat, lng) => new firebase.firestore.GeoPoint(lat, lng);

function fullFeatures() {
  return {
    wheelchairEntrance: true, ramp: true, suitableElevator: true,
    accessibleRestroom: false, accessibleParking: true,
    corridorWidth: "120 سم", entranceObstacles: "عتبة صغيرة 2 سم",
    brailleSignage: false, audioGuidance: false, tactilePaving: false,
    handrails: true, staffAssistance: true, visualAlerts: false,
    signLanguage: false, quietSpace: true, notes: "المدخل الجانبي أسهل",
  };
}

function fullPlace(extra = {}) {
  return {
    name: "مستشفى النور", category: "مستشفيات",
    description: "وصف كامل للمكان ".repeat(20),
    photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg",
    photos: [
      "https://firebasestorage.googleapis.com/v0/b/x/o/1.jpg",
      "https://firebasestorage.googleapis.com/v0/b/x/o/2.jpg",
      "https://firebasestorage.googleapis.com/v0/b/x/o/3.jpg",
    ],
    entrance_photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/e.jpg",
    elevator_photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/l.jpg",
    restroom_photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/r.jpg",
    address: "شارع التحرير، الدقي", governorate: "الجيزة", city: "الدقي",
    location: geo(30.04, 31.21), geo: { geohash: "stq4s8", geopoint: geo(30.04, 31.21) },
    phone_number: "+20 2 1234 5678", website: "https://example.org",
    opening_hours: "9 ص - 9 م",
    accessibility_features: fullFeatures(),
    amenities: ["كافيتريا", "صيدلية", "موقف سيارات"],
    data_source: "business_owner", external_id: "",
    verification_status: "verified", verified_by: "admin@example.org",
    last_verified_at: ts(),
    verification_evidence: "تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-12-01",
    rating: 4.5, review_count: 12, created_at: ts(), updated_at: ts(),
    ...extra,
  };
}

function fullBusiness(ownerId, extra = {}) {
  return {
    ownerId, business_name: "مستشفى النور", category: "مستشفيات",
    phone_number: "+20 2 1234 5678", email: "owner@example.org",
    status: "pending", verificationStatus: "pending", subscription_tier: "free",
    branch_place_ids: [], description: "وصف", address: "شارع التحرير",
    governorate: "الجيزة", city: "الدقي", opening_hours: "9 ص - 9 م",
    website: "https://example.org", location: geo(30.04, 31.21),
    workingHours: { sat: "9-21", sun: "9-21" }, services: ["كشف"],
    accessibility_features: fullFeatures(), amenities: ["كافيتريا"],
    ownerName: "صاحب المكان", ownerPhone: "+201000000000", ownerEmail: "owner@example.org",
    photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg",
    logoUrl: "https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg",
    imageUrls: ["https://firebasestorage.googleapis.com/v0/b/x/o/1.jpg"],
    has_pending_edits: false, created_at: ts(), submittedAt: ts(), updated_at: ts(),
    ...extra,
  };
}

function user(uid, role) {
  return {
    uid, role, email: `${uid}@example.org`, display_name: uid,
    phone_number: "+201000000000", governorate: "الجيزة",
    mobility_type: "كرسي متحرك", access_needs: ["مدخل بدون سلالم"],
    profile_completed: true, created_time: ts(),
  };
}

const ctx = (uid) => env.authenticatedContext(uid, { email: `${uid}@example.org`, email_verified: true }).firestore();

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
    await db.doc(`users/${OWNER}`).set(user(OWNER, "businessOwner"));
    await db.doc(`users/${ATTACKER}`).set(user(ATTACKER, "businessOwner"));
    await db.doc(`users/${ADMIN}`).set(user(ADMIN, "admin"));
    await db.doc(`businesses/${BIZ}`).set(fullBusiness(OWNER, { status: "active", branch_place_ids: [PLACE] }));
    await db.doc(`places/${PLACE}`).set(fullPlace({ business_id: BIZ }));
    await db.doc(`places/${VICTIM}`).set(fullPlace({ name: "مكان شخص آخر" }));
    await db.doc(`places/${DRAFT}`).set(fullPlace({ verification_status: "pending" }));
  });
});

// Policy (decided 2026-12-08): owners never write the public place. Their
// edits are saved on the business document (has_pending_edits) and an admin
// applies them with "approve & sync".
test("approved owner cannot write their linked public place directly", async () => {
  await assertFails(ctx(OWNER).doc(`places/${PLACE}`).update({
    name: "مستشفى النور - الفرع الرئيسي",
    accessibility_features: { ...fullFeatures(), accessibleRestroom: true },
    updated_at: ts(),
  }));
  await assertFails(ctx(OWNER).doc(`places/${PLACE}`).update({ verification_status: "pending" }));
});

test("owner saves edits for review on their business (full document, app payload)", async () => {
  // Same fields as BusinessRegistrationService.updateOwnerPlaceAndNotifyAdmin.
  await assertSucceeds(ctx(OWNER).doc(`businesses/${BIZ}`).update({
    business_name: "مستشفى النور - الفرع الرئيسي", category: "مستشفيات",
    phone_number: "+20 2 9999 9999", email: "owner@example.org",
    description: "وصف جديد ".repeat(30), address: "عنوان جديد",
    governorate: "القاهرة", city: "مدينة نصر", opening_hours: "24 ساعة",
    website: "https://new.example.org", location: geo(30.05, 31.33),
    photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/n.jpg",
    logoUrl: "https://firebasestorage.googleapis.com/v0/b/x/o/n.jpg",
    entrance_photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/ne.jpg",
    elevator_photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/nl.jpg",
    restroom_photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/nr.jpg",
    accessibility_features: { ...fullFeatures(), ramp: false },
    amenities: ["مصعد"], has_pending_edits: true,
    last_edit_summary: "قام صاحب المكان بتحديث بيانات وتجهيزات الإتاحة.",
    updated_at: ts(),
  }));
});

test("owner cannot approve their own business or change its plan", async () => {
  await env.withSecurityRulesDisabled((c) =>
    c.firestore().doc(`businesses/${BIZ}`).update({ status: "pending" }));
  await assertFails(ctx(OWNER).doc(`businesses/${BIZ}`).update({ status: "active" }));
  await assertFails(ctx(OWNER).doc(`businesses/${BIZ}`).update({ subscription_tier: "pro" }));
});

test("admin applies reviewed owner edits to the place (approve & sync, full documents)", async () => {
  const db = ctx(ADMIN);
  await assertSucceeds(db.doc(`places/${PLACE}`).set({
    name: "مستشفى النور - الفرع الرئيسي", category: "مستشفيات",
    description: "وصف جديد", address: "عنوان جديد", governorate: "القاهرة",
    city: "مدينة نصر", phone_number: "+20 2 9999 9999",
    opening_hours: "24 ساعة", website: "https://new.example.org",
    photo_url: "https://firebasestorage.googleapis.com/v0/b/x/o/n.jpg",
    location: geo(30.05, 31.33), geo: { geohash: "stq4xy", geopoint: geo(30.05, 31.33) },
    accessibility_features: { ...fullFeatures(), ramp: false },
    business_id: BIZ, data_source: "business_owner",
    verification_status: "verified", verified_by: "admin@example.org",
    last_verified_at: ts(), updated_at: ts(),
  }, { merge: true }));
  await assertSucceeds(db.doc(`businesses/${BIZ}`).update({
    status: "active", has_pending_edits: false, branch_place_ids: [PLACE],
    approved_at: ts(), updated_at: ts(),
  }));
});

test("admin approval commits as one batch (new place + business + owner + notification)", async () => {
  // Mirrors _approveAndSyncBusinessOwnerPlace in admin_dashboard_page.dart.
  const PENDING_OWNER = "pending_owner";
  const PENDING_BIZ = "biz_pending_auto_id";
  await env.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await db.doc(`users/${PENDING_OWNER}`).set(user(PENDING_OWNER, "user"));
    await db.doc(`businesses/${PENDING_BIZ}`).set(fullBusiness(PENDING_OWNER));
  });
  const db = ctx(ADMIN);
  const batch = db.batch();
  const placeRef = db.collection("places").doc();
  batch.set(placeRef, fullPlace({
    business_id: PENDING_BIZ, photos: [], created_at: ts(),
    verification_evidence: "",
  }));
  batch.update(db.doc(`businesses/${PENDING_BIZ}`), {
    status: "active", has_pending_edits: false, branch_place_ids: [placeRef.id],
    approved_at: ts(), updated_at: ts(),
  });
  batch.update(db.doc(`users/${PENDING_OWNER}`), {
    role: "businessOwner", business_application_status: "active",
    has_uploaded_place: true, updated_time: ts(),
  });
  batch.set(db.collection("notifications").doc(), {
    userId: PENDING_OWNER, title: "تم اعتماد مكانك على ONEWAY ✓",
    body: "تم اعتماد ونشر بيانات المكان على الخريطة!",
    type: "business_approved", business_id: PENDING_BIZ,
    is_read: false, created_at: ts(),
  });
  await assertSucceeds(batch.commit());
});

test("staff cannot change a business plan from the app (SEC-06)", async () => {
  await assertFails(ctx(ADMIN).doc(`businesses/${BIZ}`).update({ subscription_tier: "pro" }));
});

test("a business cannot be created with a place's document ID", async () => {
  await assertFails(ctx(ATTACKER).doc(`businesses/${VICTIM}`).set(fullBusiness(ATTACKER)));
});

test("a forged business with a place's ID grants no edit rights", async () => {
  // Simulates a document created before the fix.
  await env.withSecurityRulesDisabled((c) =>
    c.firestore().doc(`businesses/${VICTIM}`).set(fullBusiness(ATTACKER, { status: "active" })));
  await assertFails(ctx(ATTACKER).doc(`places/${VICTIM}`).update({
    accessibility_features: { ...fullFeatures(), ramp: false },
  }));
});

test("a forged business with a place's ID grants no read of unpublished places", async () => {
  await env.withSecurityRulesDisabled((c) =>
    c.firestore().doc(`businesses/${DRAFT}`).set(fullBusiness(ATTACKER)));
  await assertFails(ctx(ATTACKER).doc(`places/${DRAFT}`).get());
});

test("another owner cannot edit someone else's business", async () => {
  await assertFails(ctx(ATTACKER).doc(`businesses/${BIZ}`).update({ business_name: "x" }));
});

test("signed-out visitors can read published places only", async () => {
  const anon = env.unauthenticatedContext().firestore();
  await assertSucceeds(anon.doc(`places/${VICTIM}`).get());
  await assertFails(anon.doc(`places/${DRAFT}`).get());
});

test("owner can read their own unpublished linked place", async () => {
  await env.withSecurityRulesDisabled((c) =>
    c.firestore().doc(`places/${PLACE}`).update({ verification_status: "pending" }));
  await assertSucceeds(ctx(OWNER).doc(`places/${PLACE}`).get());
});

test("a new user can still register a business with an auto ID (full document)", async () => {
  await env.withSecurityRulesDisabled((c) =>
    c.firestore().doc("users/new_user").set(user("new_user", "user")));
  await assertSucceeds(ctx("new_user").collection("businesses").add(fullBusiness("new_user")));
});

test("admin can still edit any place (full document)", async () => {
  await assertSucceeds(ctx(ADMIN).doc(`places/${VICTIM}`).set(
    fullPlace({ name: "تعديل الأدمن", updated_at: ts() })));
});
