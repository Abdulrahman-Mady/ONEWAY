// Keeps Firebase Auth custom claims in step with users/{uid}.role
// (audit SEC-03).
//
// The app and the admin dashboard change roles by writing users/{uid}.role,
// while Firestore rules also accept the `role` / `superAdmin` token claims.
// Without this sync a role removed in Firestore stayed active through an old
// claim. The users document is the source of truth; claims follow it.

const ROLES = new Set(["user", "businessOwner", "moderator", "admin", "superAdmin"]);

function normalizeRole(value) {
  return typeof value === "string" && ROLES.has(value) ? value : "user";
}

/**
 * Claims after a role change, or null when nothing needs to change.
 * Other claims are kept. `superAdmin` is cleared only when the document leaves
 * the superAdmin role: an owner whose profile document was recreated as 'user'
 * keeps a superAdmin claim until a superAdmin changes that role on purpose.
 * @param {object|undefined} existingClaims current custom claims
 * @param {unknown} beforeRole users/{uid}.role before the write
 * @param {unknown} afterRole users/{uid}.role after the write
 * @return {object|null} claims to set, or null
 */
function nextRoleClaims(existingClaims, beforeRole, afterRole) {
  const before = normalizeRole(beforeRole);
  const after = normalizeRole(afterRole);
  if (before === after) return null;

  const claims = { ...(existingClaims || {}) };
  claims.role = after;
  if (after === "superAdmin") {
    claims.superAdmin = true;
  } else if (before === "superAdmin") {
    claims.superAdmin = false;
  }

  const unchanged =
    (existingClaims || {}).role === claims.role &&
    (existingClaims || {}).superAdmin === claims.superAdmin;
  return unchanged ? null : claims;
}

/**
 * Builds the users/{uid} onUpdate trigger.
 * @return {object} the Cloud Function
 */
function createRoleClaimsSync({ functions, admin, writeAuditLog }) {
  return functions.firestore
    .document("users/{uid}")
    .onUpdate(async (change, context) => {
      const beforeRole = change.before.data()?.role;
      const afterRole = change.after.data()?.role;
      if (normalizeRole(beforeRole) === normalizeRole(afterRole)) return null;

      const uid = context.params.uid;
      const target = await admin.auth().getUser(uid).catch(() => null);
      if (!target) return null;

      const claims = nextRoleClaims(target.customClaims, beforeRole, afterRole);
      if (!claims) return null;

      await admin.auth().setCustomUserClaims(uid, claims);
      await writeAuditLog({
        actorUid: "system:onUserRoleChanged",
        action: "role_claims_synced",
        targetUid: uid,
        metadata: {
          from: normalizeRole(beforeRole),
          to: normalizeRole(afterRole),
        },
      }).catch(() => {});
      return null;
    });
}

module.exports = { nextRoleClaims, normalizeRole, createRoleClaimsSync };
