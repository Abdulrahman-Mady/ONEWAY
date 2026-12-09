// "Visited by ONEWAY" field visits (audit BIZ-01).
//
// The badge must stand for a real, documented visit by the ONEWAY team, not
// for a free-text string any client could write. Each visit is a record in
// fieldVisits/{id} written only by these callables, with the inspector taken
// from the caller's sign-in (never from the request) and the visit date
// checked on the server. The place keeps a pointer to its latest visit
// (field_visit_id, field_visit_at); the app shows the badge while that visit
// is less than VISIT_VALIDITY_DAYS old.
//
// verification_evidence is still written in the 1.0.6 format so installed
// apps, the share page and assistantQuery keep showing the badge.

const { Timestamp } = require("firebase-admin/firestore");

const VISIT_VALIDITY_DAYS = 365;
// A visit must be recorded soon after it happened, so dates stay trustworthy.
const MAX_RECORDING_DELAY_DAYS = 90;
const DAY_MS = 24 * 60 * 60 * 1000;

const CHECKLIST_KEYS = new Set([
  "wheelchairEntrance", "ramp", "suitableElevator", "accessibleRestroom",
  "accessibleParking", "brailleSignage", "audioGuidance", "tactilePaving",
  "handrails", "staffAssistance", "visualAlerts", "signLanguage", "quietSpace",
]);

const EVIDENCE_PREFIX = "تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ";

function isValidPlaceId(id) {
  return typeof id === "string" &&
    id.trim().length > 0 &&
    id.length <= 128 &&
    /^[^\s/\\?#\u0000-\u001F\u007F]+$/.test(id);
}

/** YYYY-MM-DD of a Date, in Cairo time (the team's working calendar). */
function cairoDate(date) {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit",
  }).format(date);
}

/** Same text the app wrote in 1.0.6 (field_verification.dart). */
function evidenceText(visitedAt, notes) {
  const base = `${EVIDENCE_PREFIX} ${cairoDate(visitedAt)}`;
  const extra = typeof notes === "string" ? notes.trim() : "";
  return extra ? `${base} — ${extra}` : base;
}

/**
 * Validates a recordFieldVisit request. Returns {value} or {error}.
 * @param {object} data request data
 * @param {Date} now current time
 * @return {{value?: object, error?: string}}
 */
function validateVisitInput(data, now = new Date()) {
  const d = data || {};
  const placeId = typeof d.placeId === "string" ? d.placeId.trim() : "";
  if (!isValidPlaceId(placeId)) return { error: "A valid placeId is required." };

  if (typeof d.visitedOn !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(d.visitedOn)) {
    return { error: "visitedOn must be a date in the form YYYY-MM-DD." };
  }
  // Noon UTC of that calendar day: the same day in Cairo, whatever the hour.
  const visitedAt = new Date(`${d.visitedOn}T12:00:00Z`);
  if (Number.isNaN(visitedAt.getTime()) || cairoDate(visitedAt) !== d.visitedOn) {
    return { error: "visitedOn is not a real calendar date." };
  }
  if (d.visitedOn > cairoDate(now)) {
    return { error: "A visit cannot be in the future." };
  }
  if (now.getTime() - visitedAt.getTime() > MAX_RECORDING_DELAY_DAYS * DAY_MS) {
    return { error: `Visits must be recorded within ${MAX_RECORDING_DELAY_DAYS} days.` };
  }

  const checklist = {};
  if (d.checklist !== undefined && d.checklist !== null) {
    if (typeof d.checklist !== "object" || Array.isArray(d.checklist)) {
      return { error: "checklist must be an object of true/false values." };
    }
    for (const [key, value] of Object.entries(d.checklist)) {
      if (!CHECKLIST_KEYS.has(key)) return { error: `Unknown checklist item: ${key}.` };
      if (typeof value !== "boolean") return { error: `Checklist item ${key} must be true or false.` };
      checklist[key] = value;
    }
  }
  if (Object.keys(checklist).length === 0) {
    return { error: "The checklist must record at least one checked feature." };
  }

  const notes = typeof d.notes === "string" ? d.notes.trim() : "";
  if (notes.length > 1000) return { error: "Notes must be at most 1000 characters." };

  const photoUrls = Array.isArray(d.photoUrls) ? d.photoUrls : [];
  if (photoUrls.length > 10) return { error: "At most 10 photos." };
  for (const url of photoUrls) {
    if (typeof url !== "string" || url.length > 2048 || !/^https:\/\//.test(url)) {
      return { error: "Photo links must be https URLs." };
    }
  }

  return { value: { placeId, visitedAt, checklist, notes, photoUrls } };
}

/** Whether a visit date still supports the badge. */
function isVisitValid(visitedAt, now = new Date()) {
  if (!(visitedAt instanceof Date) || Number.isNaN(visitedAt.getTime())) return false;
  return now.getTime() - visitedAt.getTime() <= VISIT_VALIDITY_DAYS * DAY_MS;
}

function toDateOrNull(value) {
  if (!value) return null;
  if (value instanceof Date) return value;
  if (typeof value.toDate === "function") return value.toDate();
  return null;
}

/**
 * The badge rule shared by the server (share page, text assistant) and the
 * app (PlacesRecord.isGenuinelyVerified): a published place with field
 * evidence, whose latest visit (or, for places checked before visit
 * records existed, the last check) is less than VISIT_VALIDITY_DAYS old.
 * A 1.0.6-era place with evidence but no date keeps its badge.
 * @param {object} place place document data
 * @param {Date} now current time
 * @return {boolean}
 */
function hasValidFieldVisit(place, now = new Date()) {
  if (place?.verification_status !== "verified") return false;
  const evidence = typeof place?.verification_evidence === "string"
    ? place.verification_evidence.trim() : "";
  if (!evidence) return false;
  const visitAt = toDateOrNull(place.field_visit_at);
  if (visitAt) return isVisitValid(visitAt, now);
  const lastCheck = toDateOrNull(place.last_verified_at);
  return lastCheck ? isVisitValid(lastCheck, now) : true;
}

/**
 * Admin check that does not depend on custom claims only: roles set from
 * the dashboard live in users/{uid}.role.
 */
async function isAdminCaller(db, context) {
  const token = context.auth?.token || {};
  if (!context.auth?.uid) return false;
  if (token.firebase?.sign_in_provider === "anonymous") return false;
  if (token.superAdmin === true || token.role === "admin" || token.role === "superAdmin") {
    return true;
  }
  const snap = await db.collection("users").doc(context.auth.uid).get().catch(() => null);
  const role = snap?.exists ? snap.data()?.role : "";
  return role === "admin" || role === "superAdmin";
}

function createFieldVisitFunctions({ functions, db, FieldValue, writeAuditLog }) {
  const { HttpsError } = functions.https;

  const recordFieldVisit = functions.https.onCall(async (data, context) => {
    if (!(await isAdminCaller(db, context))) {
      throw new HttpsError("permission-denied", "Only ONEWAY administrators can record field visits.");
    }
    const parsed = validateVisitInput(data);
    if (parsed.error) throw new HttpsError("invalid-argument", parsed.error);
    const { placeId, visitedAt, checklist, notes, photoUrls } = parsed.value;

    const uid = context.auth.uid;
    const email = typeof context.auth.token.email === "string" ? context.auth.token.email : "";
    const placeRef = db.collection("places").doc(placeId);
    const visitRef = db.collection("fieldVisits").doc();

    await db.runTransaction(async (tx) => {
      const placeSnap = await tx.get(placeRef);
      if (!placeSnap.exists) throw new HttpsError("not-found", "Place not found.");
      const place = placeSnap.data() || {};
      if (place.verification_status !== "verified") {
        throw new HttpsError("failed-precondition", "Publish the place before recording a field visit.");
      }
      const previousId = typeof place.field_visit_id === "string" ? place.field_visit_id : "";
      if (previousId) {
        const prevRef = db.collection("fieldVisits").doc(previousId);
        const prevSnap = await tx.get(prevRef);
        if (prevSnap.exists && prevSnap.data()?.status === "active") {
          tx.update(prevRef, { status: "superseded", superseded_by: visitRef.id });
        }
      }
      tx.set(visitRef, {
        place_id: placeId,
        place_name: typeof place.name === "string" ? place.name.slice(0, 200) : "",
        inspector_uid: uid,
        inspector_email: email,
        visited_at: Timestamp.fromDate(visitedAt),
        recorded_at: FieldValue.serverTimestamp(),
        checklist,
        notes,
        photo_urls: photoUrls,
        status: "active",
        source: "field",
      });
      tx.update(placeRef, {
        field_visit_id: visitRef.id,
        field_visit_at: Timestamp.fromDate(visitedAt),
        verification_evidence: evidenceText(visitedAt, notes),
        verified_by: email,
        last_verified_at: Timestamp.fromDate(visitedAt),
        updated_at: FieldValue.serverTimestamp(),
      });
    });

    await writeAuditLog({
      actorUid: uid,
      action: "field_visit_recorded",
      targetUid: uid,
      metadata: { placeId, visitId: visitRef.id, visitedOn: cairoDate(visitedAt) },
    }).catch(() => {});
    return { visitId: visitRef.id, visitedOn: cairoDate(visitedAt) };
  });

  const revokeFieldVisit = functions.https.onCall(async (data, context) => {
    if (!(await isAdminCaller(db, context))) {
      throw new HttpsError("permission-denied", "Only ONEWAY administrators can revoke field visits.");
    }
    const placeId = typeof data?.placeId === "string" ? data.placeId.trim() : "";
    if (!isValidPlaceId(placeId)) throw new HttpsError("invalid-argument", "A valid placeId is required.");
    const reason = typeof data?.reason === "string" ? data.reason.trim() : "";
    if (!reason || reason.length > 500) {
      throw new HttpsError("invalid-argument", "A reason (up to 500 characters) is required.");
    }

    const uid = context.auth.uid;
    const placeRef = db.collection("places").doc(placeId);
    let visitId = "";
    await db.runTransaction(async (tx) => {
      const placeSnap = await tx.get(placeRef);
      if (!placeSnap.exists) throw new HttpsError("not-found", "Place not found.");
      const place = placeSnap.data() || {};
      visitId = typeof place.field_visit_id === "string" ? place.field_visit_id : "";
      if (visitId) {
        const visitRef = db.collection("fieldVisits").doc(visitId);
        const visitSnap = await tx.get(visitRef);
        if (visitSnap.exists) {
          tx.update(visitRef, {
            status: "revoked",
            revoked_by: uid,
            revoked_at: FieldValue.serverTimestamp(),
            revoke_reason: reason,
          });
        }
      }
      // Also clears a 1.0.6-style badge (evidence text without a record).
      tx.update(placeRef, {
        field_visit_id: FieldValue.delete(),
        field_visit_at: FieldValue.delete(),
        verification_evidence: "",
        updated_at: FieldValue.serverTimestamp(),
      });
    });

    await writeAuditLog({
      actorUid: uid,
      action: "field_visit_revoked",
      targetUid: uid,
      metadata: { placeId, visitId, reason },
    }).catch(() => {});
    return { revoked: true, visitId };
  });

  return { recordFieldVisit, revokeFieldVisit };
}

module.exports = {
  VISIT_VALIDITY_DAYS,
  MAX_RECORDING_DELAY_DAYS,
  CHECKLIST_KEYS,
  cairoDate,
  evidenceText,
  validateVisitInput,
  isVisitValid,
  hasValidFieldVisit,
  isAdminCaller,
  createFieldVisitFunctions,
};
