const { test } = require("node:test");
const assert = require("node:assert/strict");
const { nextRoleClaims } = require("./role_claims");

test("demoting an admin in Firestore removes the admin claim", () => {
  assert.deepEqual(
    nextRoleClaims({ role: "admin" }, "admin", "user"),
    { role: "user" },
  );
});

test("promotion sets the role claim and keeps unrelated claims", () => {
  assert.deepEqual(
    nextRoleClaims({ beta: true }, "user", "businessOwner"),
    { beta: true, role: "businessOwner" },
  );
});

test("leaving superAdmin clears the superAdmin claim", () => {
  assert.deepEqual(
    nextRoleClaims({ superAdmin: true }, "superAdmin", "admin"),
    { superAdmin: false, role: "admin" },
  );
});

test("becoming superAdmin sets the superAdmin claim", () => {
  assert.deepEqual(
    nextRoleClaims({}, "admin", "superAdmin"),
    { role: "superAdmin", superAdmin: true },
  );
});

test("an owner recreated as 'user' keeps the superAdmin claim on other role changes", () => {
  assert.deepEqual(
    nextRoleClaims({ superAdmin: true }, "user", "businessOwner"),
    { superAdmin: true, role: "businessOwner" },
  );
});

test("no change when the role did not change or claims already match", () => {
  assert.equal(nextRoleClaims({ role: "admin" }, "admin", "admin"), null);
  assert.equal(nextRoleClaims({ role: "user" }, "admin", "user"), null);
});

test("unknown role values are treated as 'user'", () => {
  assert.deepEqual(nextRoleClaims({ role: "admin" }, "admin", "root"), { role: "user" });
  assert.equal(nextRoleClaims({}, undefined, "user"), null);
});
