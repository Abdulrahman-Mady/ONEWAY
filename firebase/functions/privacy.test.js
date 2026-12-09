const { test } = require("node:test");
const assert = require("node:assert/strict");
const { needsScrub, reporterDetails, isPrivateUserFile, anonymousAuthorId } = require("./privacy");
const { aggregateRatings } = require("./reviews");

test("only verified reports that still name or locate the reporter are scrubbed", () => {
  assert.equal(needsScrub({ status: "verified", user_name: "سارة", location: { lat: 1 } }), true);
  assert.equal(needsScrub({ status: "verified", user_name: "a@b.com" }), true);
  assert.equal(needsScrub({ status: "verified" }), false);
  assert.equal(needsScrub({ status: "verified", user_name: "  " }), false);
  assert.equal(needsScrub({ status: "new", user_name: "سارة" }), false);
  assert.deepEqual(Object.keys(reporterDetails({ user_name: "x", location: {}, description: "d" })),
    ["user_name", "location"]);
});

test("account deletion removes private files but keeps photos of public places", () => {
  const uid = "u1";
  assert.equal(isPrivateUserFile("users/u1/avatar.jpg", uid), true);
  assert.equal(isPrivateUserFile("users/u1/profile/2026.jpg", uid), true);
  assert.equal(isPrivateUserFile("reports/u1/r9/1.jpg", uid), true);
  assert.equal(isPrivateUserFile("users/u1/places/entrance.jpg", uid), false);
  assert.equal(isPrivateUserFile("users/u1/businesses/logo.jpg", uid), false);
  assert.equal(isPrivateUserFile("users/u10/avatar.jpg", uid), false);
  assert.equal(isPrivateUserFile("reports/u10/r/1.jpg", uid), false);
});

test("one person counts once per place: their latest review wins", () => {
  const at = (iso) => ({ toMillis: () => Date.parse(iso) });
  const r = aggregateRatings([
    { id: "a", data: { createdBy: "u1", rating: 1, created_at: at("2026-12-01") } },
    { id: "b", data: { createdBy: "u1", rating: 1, created_at: at("2026-12-02") } },
    { id: "c", data: { createdBy: "u1", rating: 5, created_at: at("2026-12-03") } },
    { id: "d", data: { createdBy: "u2", rating: 3, created_at: at("2026-12-01") } },
  ]);
  assert.deepEqual(r, { average: 4, count: 2 });
});

test("an edit (updated_at) makes a review the latest one", () => {
  const at = (iso) => ({ toMillis: () => Date.parse(iso) });
  const r = aggregateRatings([
    { id: "a", data: { createdBy: "u1", rating: 2, created_at: at("2026-12-01"), updated_at: at("2026-12-05") } },
    { id: "b", data: { createdBy: "u1", rating: 5, created_at: at("2026-12-03") } },
  ]);
  assert.deepEqual(r, { average: 2, count: 1 });
});

test("anonymised reviews of different deleted accounts each count", () => {
  const r = aggregateRatings([
    { id: "a", data: { createdBy: "deleted_user", rating: 4 } },
    { id: "b", data: { createdBy: "deleted_user", rating: 2 } },
    { id: "c", data: { createdBy: "u3", rating: 9 } },
  ]);
  assert.deepEqual(r, { average: 3, count: 2 });
  assert.deepEqual(aggregateRatings([]), { average: 0, count: 0 });
});

test("deleted accounts get a random anonymous id, one per deletion", () => {
  const a = anonymousAuthorId();
  const b = anonymousAuthorId();
  assert.match(a, /^deleted_[0-9a-f]{20}$/);
  assert.notEqual(a, b);
  // One deleted person's two reviews still count once.
  assert.deepEqual(aggregateRatings([
    { id: "x", data: { createdBy: a, rating: 1, created_at: { toMillis: () => 1 } } },
    { id: "y", data: { createdBy: a, rating: 5, created_at: { toMillis: () => 2 } } },
  ]), { average: 5, count: 1 });
});
