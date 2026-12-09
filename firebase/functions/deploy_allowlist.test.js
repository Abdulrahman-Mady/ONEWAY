// Guards the deploy path (audit DEP-01): every function in
// deploy-allowlist.json must be exported by index.js, and assistantQuery must
// stay exported while installed 1.0.6 apps call it.
const { test } = require("node:test");
const assert = require("node:assert/strict");

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || "demo-oneway";
process.env.FIREBASE_CONFIG = process.env.FIREBASE_CONFIG ||
  JSON.stringify({ projectId: "demo-oneway" });

const index = require("./index");
const { functions: allowlist } = require("./deploy-allowlist.json");

test("every allowlisted function is exported by index.js", () => {
  for (const name of allowlist) {
    assert.ok(index[name], `${name} is in deploy-allowlist.json but not exported`);
  }
});

test("assistantQuery is still exported and deployable (used by 1.0.6 apps)", () => {
  assert.ok(index.assistantQuery);
  assert.ok(allowlist.includes("assistantQuery"));
});

test("unsafe role and business functions are not allowlisted", () => {
  for (const name of [
    "onBusinessCreated", "onBusinessStatusChange", "onUserCreated",
    "setUserRole", "setUserRoleByAdmin", "approveBusinessApplication",
    "rejectBusinessApplication", "suspendBusiness",
  ]) {
    assert.ok(!allowlist.includes(name), `${name} must not be deployed yet`);
  }
});
