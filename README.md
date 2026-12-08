# paperclip-flux

[Paperclip](https://github.com/paperclipai/paperclip) (MIT) packaged for Flux:
`runonflux/paperclip-flux` on Docker Hub.

| Tag | Meaning |
|---|---|
| `latest` | the newest tested image; running instances follow it |
| `1.0.0` … | this repository's `VERSION` |
| `paperclip-2026.1117.0` … | the Paperclip release inside |

## Why a separate image

Flux accepts images up to 5,000 MB of compressed layers. Upstream
`ghcr.io/paperclipai/paperclip` measured on amd64:

| Tag | Compressed |
|---|---|
| `2026.1117.0` (= `latest`, 2026-11-18) | 4,911 MB |
| `canary` (2026-11-25) | 5,648 MB, over the limit |
| this image (from 2026.1117.0) | **1,880 MB** |

This image is the upstream release copied into a clean `node:<same Node>-trixie-slim`,
without:

- `/opt/paperclip-runner`: the remote sandbox provider pack (~3.7 GB unpacked).
  Only remote OpenCode/ACPX runs in external sandboxes read it.
- The Gemini, Kimi and OpenCode CLIs. Claude Code and Codex stay.
- Tailscale, which is only for `bind=tailnet`.

Upstream application files are unchanged.

## Runtime contract

| Variable | Value |
|---|---|
| `DATABASE_URL` | PostgreSQL **15 or newer**. `authenticated` + `public` refuses the embedded database, and the migrations use `NULLS NOT DISTINCT`, which 14 rejects |
| `POSTGRES_PASSWORD` | instead of `DATABASE_URL`: the app's `flux-pg-cluster` component (`runonflux/flux-pg-cluster:latest-pg15`, `POSTGRES_DB=paperclip`) gets the same value as `POSTGRES_SUPERUSER_PASSWORD`, and `flux-start.sh` builds `postgresql://postgres:<password>@pgcluster:5433/paperclip`, percent-encoded. `POSTGRES_USER`, `POSTGRES_HOST`, `POSTGRES_PORT` and `POSTGRES_DB` override the parts |
| `PAPERCLIP_PUBLIC_URL` | the app's https domain |
| `BETTER_AUTH_SECRET` | `openssl rand -hex 32`, generated once, never changed |
| `PAPERCLIP_TOOL_ACTION_SIGNING_SECRET` | `openssl rand -hex 32`, generated once, never changed |
| `PAPERCLIP_SECRETS_MASTER_KEY` | `openssl rand -hex 32`, encrypts agent API keys; losing it loses them |
| `PAPERCLIP_BOOTSTRAP_TOKEN` | `pcp_bootstrap_` + 48 hex chars; the owner opens `<PUBLIC_URL>/invite/<token>` |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY` | optional; keys can also be set in the UI |

Port `3100`, data in `/paperclip` (uploads, agent workspaces, local secrets
key). The image defaults to `PAPERCLIP_DEPLOYMENT_EXPOSURE=public` and
`PAPERCLIP_TELEMETRY_DISABLED=1`.

One server process can open up to 73 database connections (upstream
`docs/deploy/database.md`); it held 11 when idle.

### Owner invite

`flux-bootstrap.mjs` runs next to the server. Once `/api/health` reports
`bootstrap_pending`, it stores the SHA-256 of `PAPERCLIP_BOOTSTRAP_TOKEN` as a
`bootstrap_ceo` invite, the same row `paperclipai auth bootstrap-ceo` writes.
It does nothing when an admin exists or the invite is already stored.

## Build and test

```sh
docker build -t paperclip-flux:dev .
bash tests/image-test.sh paperclip-flux:dev postgres:15-alpine
```

The image test checks the first boot, the owner invite, that a stranger who
signs up gets nothing, that the used token is spent, a restart, and the agent
CLIs. The host port must equal the container port (3100), because Better Auth
rejects a sign-up whose Origin port differs.

`scripts/upstream.mjs` reads a release from GitHub and GHCR without pulling it
(`latest`, `info <version>`), and `apply <version>` pins the Dockerfile to it.

## Publishing

- `build.yml` checks the pins against the registry, builds, fails above
  4,500 MB compressed, runs the image test, and on `main` only pushes
  `latest`, `VERSION` and `paperclip-<release>`.
- `paperclip-update.yml` looks for a new stable release twice on Mondays and
  Thursdays and opens a pull request; it never publishes. Merging is the
  decision, because FluxOS moves every instance on `latest` within six hours.

Secrets: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`.

## Versions

- 1.0.1: Paperclip 2026.1207.0 (from 2026.1117.0; upstream image 5252 MB). Release notes: https://github.com/paperclipai/paperclip/releases/tag/v2026.1207.0

- 1.0.0: Paperclip 2026.1117.0.
