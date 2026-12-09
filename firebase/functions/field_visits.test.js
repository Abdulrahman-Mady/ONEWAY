const { test } = require("node:test");
const assert = require("node:assert/strict");
const {
  validateVisitInput,
  evidenceText,
  isVisitValid,
  cairoDate,
} = require("./field_visits");

const NOW = new Date("2026-12-08T10:00:00Z");
const ok = (extra = {}) => ({
  placeId: "place_1",
  visitedOn: "2026-12-07",
  checklist: { ramp: true, accessibleRestroom: false },
  notes: "المنحدر بميل مناسب",
  ...extra,
});

test("a correct visit is accepted and normalized", () => {
  const r = validateVisitInput(ok(), NOW);
  assert.equal(r.error, undefined);
  assert.equal(r.value.placeId, "place_1");
  assert.equal(cairoDate(r.value.visitedAt), "2026-12-07");
  assert.deepEqual(r.value.checklist, { ramp: true, accessibleRestroom: false });
  assert.deepEqual(r.value.photoUrls, []);
});

test("today is allowed, a future date is not", () => {
  assert.equal(validateVisitInput(ok({ visitedOn: "2026-12-08" }), NOW).error, undefined);
  assert.match(validateVisitInput(ok({ visitedOn: "2026-12-09" }), NOW).error, /future/);
});

test("visits older than 90 days cannot be recorded", () => {
  assert.equal(validateVisitInput(ok({ visitedOn: "2026-09-15" }), NOW).error, undefined);
  assert.match(validateVisitInput(ok({ visitedOn: "2026-08-01" }), NOW).error, /within 90 days/);
});

test("malformed and impossible dates are rejected", () => {
  assert.match(validateVisitInput(ok({ visitedOn: "7/12/2026" }), NOW).error, /YYYY-MM-DD/);
  assert.match(validateVisitInput(ok({ visitedOn: "2026-02-30" }), NOW).error, /real calendar date/);
});

test("checklist must have known keys with true/false values, at least one", () => {
  assert.match(validateVisitInput(ok({ checklist: {} }), NOW).error, /at least one/);
  assert.match(validateVisitInput(ok({ checklist: { pool: true } }), NOW).error, /Unknown/);
  assert.match(validateVisitInput(ok({ checklist: { ramp: "yes" } }), NOW).error, /true or false/);
  assert.match(validateVisitInput(ok({ checklist: [true] }), NOW).error, /object/);
});

test("place id, notes and photos are bounded", () => {
  assert.match(validateVisitInput(ok({ placeId: "a/b" }), NOW).error, /placeId/);
  assert.match(validateVisitInput(ok({ notes: "x".repeat(1001) }), NOW).error, /1000/);
  assert.match(validateVisitInput(ok({ photoUrls: ["http://x.org/a.jpg"] }), NOW).error, /https/);
  assert.match(validateVisitInput(ok({ photoUrls: Array(11).fill("https://x.org/a.jpg") }), NOW).error, /10/);
});

test("evidence text keeps the 1.0.6 format", () => {
  const d = new Date("2026-12-07T12:00:00Z");
  assert.equal(evidenceText(d, ""), "تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-12-07");
  assert.equal(
    evidenceText(d, " المصعد يعمل "),
    "تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-12-07 — المصعد يعمل",
  );
});

test("a visit supports the badge for 365 days", () => {
  assert.equal(isVisitValid(new Date("2025-12-09T12:00:00Z"), NOW), true);
  assert.equal(isVisitValid(new Date("2025-12-07T12:00:00Z"), NOW), false);
  assert.equal(isVisitValid(null, NOW), false);
});

test("shared badge rule: published + evidence + visit under 12 months", () => {
  const { hasValidFieldVisit } = require("./field_visits");
  const ev = "تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-12-01";
  const recent = new Date("2026-12-01T12:00:00Z");
  const old = new Date("2025-11-01T12:00:00Z");
  assert.equal(hasValidFieldVisit({ verification_status: "verified", verification_evidence: ev, field_visit_at: recent }, NOW), true);
  assert.equal(hasValidFieldVisit({ verification_status: "verified", verification_evidence: ev, field_visit_at: old }, NOW), false);
  assert.equal(hasValidFieldVisit({ verification_status: "verified", verification_evidence: ev, last_verified_at: old }, NOW), false);
  assert.equal(hasValidFieldVisit({ verification_status: "verified", verification_evidence: ev }, NOW), true);
  assert.equal(hasValidFieldVisit({ verification_status: "verified", verification_evidence: "" }, NOW), false);
  assert.equal(hasValidFieldVisit({ verification_status: "needsUpdate", verification_evidence: ev }, NOW), false);
  // Firestore Timestamp-like values work too.
  assert.equal(hasValidFieldVisit({ verification_status: "verified", verification_evidence: ev, field_visit_at: { toDate: () => recent } }, NOW), true);
});
