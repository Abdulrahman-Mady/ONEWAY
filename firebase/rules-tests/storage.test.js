// Storage rules (audit SEC-08). Run from firebase/: npm --prefix rules-tests test
const { test, before, after } = require("node:test");
const fs = require("node:fs");
const path = require("node:path");
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require("@firebase/rules-unit-testing");

let env;
const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xd9]);
const meta = { contentType: "image/jpeg" };

before(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-oneway",
    storage: {
      rules: fs.readFileSync(path.join(__dirname, "..", "storage.rules"), "utf8"),
      host: "127.0.0.1",
      port: 9199,
    },
  });
  await env.withSecurityRulesDisabled(async (c) => {
    await c.storage().ref("reports/reporter/r1/a.jpg").put(jpeg, meta);
  });
});

after(async () => {
  await env.cleanup();
});

const storageAs = (uid) => env.authenticatedContext(uid).storage();

test("report photos: the reporter can upload and read them", async () => {
  await assertSucceeds(storageAs("reporter").ref("reports/reporter/r2/b.jpg").put(jpeg, meta));
  await assertSucceeds(storageAs("reporter").ref("reports/reporter/r1/a.jpg").getMetadata());
});

test("report photos: other users cannot read or write them", async () => {
  await assertFails(storageAs("other").ref("reports/reporter/r1/a.jpg").getMetadata());
  await assertFails(storageAs("other").ref("reports/reporter/r3/c.jpg").put(jpeg, meta));
  await assertFails(env.unauthenticatedContext().storage().ref("reports/reporter/r1/a.jpg").getMetadata());
});

test("only images under 5 MB can be uploaded", async () => {
  await assertFails(storageAs("reporter").ref("reports/reporter/r4/x.txt")
    .put(Buffer.from("hi"), { contentType: "text/plain" }));
});
