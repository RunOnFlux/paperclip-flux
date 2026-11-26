// First-boot owner invite for Paperclip on Flux.
//
// A fresh `authenticated` instance stays in `bootstrap_pending` until someone
// accepts a `bootstrap_ceo` invite. Upstream creates that invite with
// `paperclipai auth bootstrap-ceo`, which needs a shell in the container and
// prints the link to the terminal. On Flux the owner has neither.
//
// Instead, the deploy flow generates PAPERCLIP_BOOTSTRAP_TOKEN, keeps it in
// the encrypted (enterprise) spec and shows the owner
// `<PAPERCLIP_PUBLIC_URL>/invite/<token>`. This script stores only the token's
// SHA-256, exactly as upstream does (cli/src/commands/auth-bootstrap-ceo.ts).
//
// It never touches an instance that already has an admin, never revokes an
// invite and never writes anything else. Every failure is logged and the
// script exits; the server keeps running either way.
import { createHash } from "node:crypto";
import { createRequire } from "node:module";

const log = (msg) => console.log(`${new Date().toISOString()} flux-bootstrap: ${msg}`);

const token = (process.env.PAPERCLIP_BOOTSTRAP_TOKEN ?? "").trim();
if (!token) {
  log("PAPERCLIP_BOOTSTRAP_TOKEN not set; skipping owner invite");
  process.exit(0);
}
if (!/^pcp_bootstrap_[0-9a-f]{48}$/.test(token)) {
  log("PAPERCLIP_BOOTSTRAP_TOKEN must be pcp_bootstrap_ followed by 48 hex characters; skipping");
  process.exit(0);
}

const port = process.env.PORT ?? "3100";
const healthUrl = `http://127.0.0.1:${port}/api/health`;
const dbUrl =
  process.env.DATABASE_URL ||
  `postgres://paperclip:paperclip@127.0.0.1:${process.env.PAPERCLIP_EMBEDDED_POSTGRES_PORT ?? "54329"}/paperclip`;
const expiresHours = Math.max(1, Math.min(24 * 30, Number(process.env.PAPERCLIP_BOOTSTRAP_EXPIRES_HOURS ?? 720) || 720));

// Wait until the server has migrated the database and answers health.
let health = null;
const deadline = Date.now() + 15 * 60 * 1000;
while (Date.now() < deadline) {
  try {
    const res = await fetch(healthUrl, { signal: AbortSignal.timeout(5000) });
    if (res.ok) {
      health = await res.json();
      if (health.bootstrapStatus) break;
    }
  } catch {}
  await new Promise((r) => setTimeout(r, 3000));
}
if (!health?.bootstrapStatus) {
  log("server did not report bootstrap status within 15 minutes; skipping");
  process.exit(0);
}
if (health.bootstrapStatus !== "bootstrap_pending") {
  log(`bootstrap status is ${health.bootstrapStatus}; nothing to do`);
  process.exit(0);
}

const require = createRequire("/app/packages/db/package.json");
const postgres = require("postgres");
const sql = postgres(dbUrl, { max: 1, idle_timeout: 5, connect_timeout: 30, onnotice: () => {} });
try {
  const tokenHash = createHash("sha256").update(token).digest("hex");
  await sql.begin(async (tx) => {
    const [{ admins }] = await tx`
      select count(*)::int as admins from instance_user_roles where role = 'instance_admin'`;
    if (admins > 0) {
      log("instance already has an admin; nothing to do");
      return;
    }
    const existing = await tx`select id, accepted_at, revoked_at from invites where token_hash = ${tokenHash}`;
    if (existing.length > 0) {
      log("owner invite already stored; nothing to do");
      return;
    }
    await tx`
      insert into invites (invite_type, token_hash, allowed_join_types, expires_at, invited_by_user_id)
      values ('bootstrap_ceo', ${tokenHash}, 'human', now() + make_interval(hours => ${expiresHours}), 'system')`;
    log(`owner invite stored; valid for ${expiresHours} h`);
  });
} catch (err) {
  log(`could not store owner invite: ${err instanceof Error ? err.message : String(err)}`);
} finally {
  await sql.end({ timeout: 5 }).catch(() => {});
}
