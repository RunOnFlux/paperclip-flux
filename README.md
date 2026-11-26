# paperclip-flux

[Paperclip](https://github.com/paperclipai/paperclip) (MIT) packaged for Flux.

## Why a separate image

Flux accepts images up to 5,000 MB of compressed layers. Upstream
`ghcr.io/paperclipai/paperclip` measured on amd64:

| Tag | Compressed |
|---|---|
| `latest` (v2026.1117.0, 2026-11-18) | 4,911 MB |
| `canary` (2026-11-25) | 5,648 MB, over the limit |
| this image (from v2026.1117.0) | **1,880 MB** |

This image is the upstream release copied into a clean
`node:24.22.3-trixie-slim`, without:

- `/opt/paperclip-runner`: the remote sandbox provider pack (~3.7 GB unpacked).
  Only remote OpenCode/ACPX runs in external sandboxes read it.
- The Gemini, Kimi and OpenCode CLIs. Claude Code and Codex stay.
- Tailscale, which is only for `bind=tailnet`.

Upstream application files are unchanged.

## Runtime contract

| Variable | Value |
|---|---|
| `DATABASE_URL` | **required.** `authenticated` + `public` refuses the embedded PostgreSQL |
| `PAPERCLIP_PUBLIC_URL` | the app's https domain |
| `BETTER_AUTH_SECRET` | `openssl rand -hex 32`, generated once, never changed |
| `PAPERCLIP_TOOL_ACTION_SIGNING_SECRET` | `openssl rand -hex 32`, generated once, never changed |
| `PAPERCLIP_SECRETS_MASTER_KEY` | `openssl rand -hex 32`, encrypts agent API keys; losing it loses them |
| `PAPERCLIP_BOOTSTRAP_TOKEN` | `pcp_bootstrap_` + 48 hex chars; the owner opens `<PUBLIC_URL>/invite/<token>` |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY` | optional; keys can also be set in the UI |

Port `3100`, data in `/paperclip` (uploads, agent workspaces, local secrets
key). The image defaults to `PAPERCLIP_DEPLOYMENT_EXPOSURE=public` and
`PAPERCLIP_TELEMETRY_DISABLED=1`.

### Owner invite

`flux-bootstrap.mjs` runs next to the server. Once `/api/health` reports
`bootstrap_pending`, it stores the SHA-256 of `PAPERCLIP_BOOTSTRAP_TOKEN` as a
`bootstrap_ceo` invite, the same row `paperclipai auth bootstrap-ceo` writes.
It does nothing when an admin exists or the invite is already stored.

## Local test (2026-11-26, v2026.1117.0, PostgreSQL 15.20)

- Migrations applied on PostgreSQL 15 (the `flux-pg-cluster` major); the server
  listened about 25 s after start.
- The owner invite was stored. The owner signed up, accepted it and became
  instance admin (`bootstrapStatus: ready`). The token then returned "Invite
  not found" for anyone else.
- Sign-up stays open: a stranger can register but sees no company.
- After a restart, the bootstrap step reported "ready; nothing to do".
- `docker stop` finished in 2 s with a graceful drain.
- Idle: ~500 MB RAM for the app, 11 database connections. Upstream documents
  up to 73 per process.
- `claude` 2.1.325, `codex` 0.169.0 and `git` run as user `node`.

Not tested yet: a real agent run with an API key, behind the Flux proxy
(Better Auth rate limiting keys on the client IP header), failover, and an
upgrade from one release to the next.
