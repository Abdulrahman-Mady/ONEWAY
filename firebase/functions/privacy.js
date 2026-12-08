// Personal data handling (audit PRIV-01, PRIV-02).
//
// PRIV-01: deleting an account removes the user's private data and files and
// anonymises what they posted publicly (reviews, barrier reports, place
// suggestions), so no name, contact detail or account id is left behind.
//
// PRIV-02: verified barrier reports are readable by anyone (place pages show
// live warnings). The reporter's name and the GPS position they reported
// from are moved to a staff-only sub-document the moment a report is
// verified, so the public copy carries only the barrier itself.

const { randomUUID } = require("crypto");

// Anonymous author id for a deleted account. Random, so it cannot be traced
// back to the account, and one per deletion, so that person's reviews still
// count once per place (reviews.js).
const DELETED_PREFIX = "deleted_";
function anonymousAuthorId() {
  return `${DELETED_PREFIX}${randomUUID().replace(/-/g, "").slice(0, 20)}`;
}
const BATCH_LIMIT = 400;

/** Commits `ops` (functions that add one write to a batch) in chunks. */
async function commitInChunks(db, ops) {
  for (let i = 0; i < ops.length; i += BATCH_LIMIT) {
    const batch = db.batch();
    ops.slice(i, i + BATCH_LIMIT).forEach((op) => op(batch));
    await batch.commit();
  }
}

/** Fields that identify the reporter in a public barrier report. */
function reporterDetails(report) {
  const details = {};
  if (typeof report?.user_name === "string" && report.user_name.trim()) {
    details.user_name = report.user_name;
  }
  if (report?.location) details.location = report.location;
  return details;
}

/** Whether a report is public (verified) and still carries reporter details. */
function needsScrub(report) {
  return report?.status === "verified" && Object.keys(reporterDetails(report)).length > 0;
}

/**
 * Moves the reporter's name and GPS position of a verified report to
 * accessibilityReports/{id}/private/reporter (staff and the reporter only).
 * @return {Promise<boolean>} true when something was moved
 */
async function scrubVerifiedReport(db, FieldValue, reportRef) {
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(reportRef);
    if (!snap.exists) return false;
    const report = snap.data() || {};
    if (!needsScrub(report)) return false;
    const details = reporterDetails(report);
    tx.set(reportRef.collection("private").doc("reporter"), {
      ...details,
      moved_at: FieldValue.serverTimestamp(),
    }, { merge: true });
    const cleared = {};
    for (const key of Object.keys(details)) cleared[key] = FieldValue.delete();
    tx.update(reportRef, cleared);
    return true;
  });
}

/** Scrubs every verified report that still carries reporter details. */
async function scrubAllVerifiedReports(db, FieldValue) {
  const snap = await db.collection("accessibilityReports").where("status", "==", "verified").get();
  let scrubbed = 0;
  for (const doc of snap.docs) {
    if (needsScrub(doc.data()) && await scrubVerifiedReport(db, FieldValue, doc.ref)) scrubbed += 1;
  }
  return scrubbed;
}

/**
 * Storage files to delete for a user: everything under users/{uid}/ except
 * place and business photos (they illustrate public places that stay
 * listed), and every barrier-report photo under reports/{uid}/.
 */
function isPrivateUserFile(path, uid) {
  if (path.startsWith(`reports/${uid}/`)) return true;
  if (!path.startsWith(`users/${uid}/`)) return false;
  return !path.startsWith(`users/${uid}/places/`) && !path.startsWith(`users/${uid}/businesses/`);
}

async function deleteUserFiles(bucket, uid) {
  if (!bucket) return 0;
  let deleted = 0;
  for (const prefix of [`users/${uid}/`, `reports/${uid}/`]) {
    const [files] = await bucket.getFiles({ prefix });
    for (const file of files) {
      if (!isPrivateUserFile(file.name, uid)) continue;
      await file.delete({ ignoreNotFound: true });
      deleted += 1;
    }
  }
  return deleted;
}

/**
 * Removes and anonymises a user's data. Safe to run twice (deleteMyAccount
 * and then the onUserDeleted trigger for the same account).
 * @return {Promise<object>} counts per collection, for the audit log
 */
async function purgeUserData({ db, FieldValue, bucket, uid }) {
  const counts = {};
  const ops = [];
  const anonymousId = anonymousAuthorId();
  const query = (col, field) => db.collection(col).where(field, "==", uid).get();

  // Private data: deleted.
  for (const [col, field] of [
    ["favorites", "userId"],
    ["notifications", "userId"],
    ["emergencyContacts", "userId"],
    ["userBlocks", "blocker_id"],
    ["contentReports", "reporter_id"],
  ]) {
    const snap = await query(col, field);
    counts[col] = snap.size;
    snap.docs.forEach((d) => ops.push((b) => b.delete(d.ref)));
  }

  // Public contributions: kept for the community, anonymised.
  const reviews = await query("reviews", "createdBy");
  counts.reviews = reviews.size;
  reviews.docs.forEach((d) => ops.push((b) => b.update(d.ref, {
    createdBy: anonymousId, user_name: "",
  })));

  const reports = await query("accessibilityReports", "createdBy");
  counts.accessibilityReports = reports.size;
  reports.docs.forEach((d) => {
    ops.push((b) => b.update(d.ref, {
      createdBy: anonymousId,
      user_name: FieldValue.delete(),
      location: FieldValue.delete(),
      // The photo files are deleted below; drop the links with them.
      photo_urls: [],
    }));
    ops.push((b) => b.delete(d.ref.collection("private").doc("reporter")));
  });

  const submissions = await query("placeSubmissions", "submittedBy");
  counts.placeSubmissions = submissions.size;
  submissions.docs.forEach((d) => ops.push((b) => b.update(d.ref, {
    submittedBy: anonymousId,
    submitter_name: FieldValue.delete(),
    submitter_email: FieldValue.delete(),
    submitter_phone: FieldValue.delete(),
  })));

  const photoSuggestions = await query("placePhotoSuggestions", "submittedBy");
  counts.placePhotoSuggestions = photoSuggestions.size;
  photoSuggestions.docs.forEach((d) => ops.push((b) => b.update(d.ref, {
    submittedBy: anonymousId,
    submitter_name: FieldValue.delete(),
  })));

  for (const ref of [
    db.collection("users").doc(uid),
    db.collection("assistantUsage").doc(uid),
    db.collection("assistantLiveUsage").doc(uid),
  ]) {
    ops.push((b) => b.delete(ref));
  }

  await commitInChunks(db, ops);
  counts.files = await deleteUserFiles(bucket, uid);
  return counts;
}

module.exports = {
  DELETED_PREFIX,
  anonymousAuthorId,
  reporterDetails,
  needsScrub,
  scrubVerifiedReport,
  scrubAllVerifiedReports,
  isPrivateUserFile,
  purgeUserData,
};
