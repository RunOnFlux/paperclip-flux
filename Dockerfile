# Paperclip for Flux: the upstream release image without the parts Flux never
# uses, so it fits the 5,000 MB (compressed) image limit.
#
# Dropped:
#   /opt/paperclip-runner  remote sandbox provider pack (~3.7 GB unpacked).
#                          Only remote OpenCode/ACPX runs in external sandboxes
#                          (Daytona etc.) read it; local adapters never do.
#   gemini, kimi, opencode CLIs (~565 MB). Claude Code and Codex stay.
#   tailscale               only for `bind=tailnet`; Flux exposes the port.
#
# Files are copied into a clean base. Deleting them in a layer on top of the
# upstream image would not make the pull any smaller.
#
# The upstream release, pinned by tag and digest. .github/workflows/
# paperclip-update.yml moves these four lines together; the base must stay on
# the Node release upstream ships (docker run --rm <upstream> node -v).
ARG PAPERCLIP_VERSION=2026.1202.0
ARG UPSTREAM_DIGEST=sha256:ab6ee18e02ff5ea985339753dff3c1d5aec0318f1024be8e450d6f5ea71c0c57
# Upstream's stamped build values (docker inspect <upstream>), so the UI and
# /api/health report the real release.
ARG PAPERCLIP_BUILD_VERSION=v2026.1202.0-0-g1ffe1fecb
ARG PAPERCLIP_BUILD_COMMIT=1ffe1fecb0d2dab06987d89069fe502842f75d9b

FROM ghcr.io/paperclipai/paperclip:${PAPERCLIP_VERSION}@${UPSTREAM_DIGEST} AS upstream

FROM node:24.23.0-trixie-slim
ARG PAPERCLIP_VERSION
ARG PAPERCLIP_BUILD_VERSION
ARG PAPERCLIP_BUILD_COMMIT
ARG FLUX_IMAGE_VERSION=dev
ARG REVISION=
LABEL org.opencontainers.image.title="paperclip-flux" \
      org.opencontainers.image.description="Paperclip packaged for Flux" \
      org.opencontainers.image.version="${FLUX_IMAGE_VERSION}" \
      org.opencontainers.image.revision="${REVISION}" \
      org.opencontainers.image.source="https://github.com/RunOnFlux/paperclip-flux" \
      io.runonflux.paperclip.version="${PAPERCLIP_VERSION}" \
      org.opencontainers.image.licenses="MIT"

# Same OS tools as upstream (base + production stages), minus tailscale.
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates gosu curl gh git wget ripgrep python3 tini openssh-client jq \
  && rm -rf /var/lib/apt/lists/* \
  && corepack enable \
  && usermod -d /paperclip node \
  && mkdir -p /paperclip \
  && chown node:node /paperclip

# Agent CLIs kept: Claude Code (claude_local) and Codex (codex_local).
COPY --from=upstream /usr/local/lib/node_modules/@anthropic-ai /usr/local/lib/node_modules/@anthropic-ai
COPY --from=upstream /usr/local/lib/node_modules/@openai /usr/local/lib/node_modules/@openai
RUN ln -s ../lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe /usr/local/bin/claude \
  && ln -s ../lib/node_modules/@openai/codex/bin/codex.js /usr/local/bin/codex \
  && claude --version && codex --version

COPY --from=upstream /usr/local/bin/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY --link --from=upstream /app/node_modules /app/node_modules
COPY --from=upstream --exclude=node_modules /app /app

COPY flux-bootstrap.mjs /usr/local/lib/paperclip-flux/flux-bootstrap.mjs
COPY flux-start.sh /usr/local/bin/flux-start.sh
RUN chmod +x /usr/local/bin/flux-start.sh /usr/local/bin/docker-entrypoint.sh

WORKDIR /app
# Upstream runtime environment, without PAPERCLIP_RUNNER_REMOTE_PROVIDER_PACK_PATH.
# Flux serves the app on a public domain, so exposure is public.
ENV NODE_ENV=production \
  HOME=/paperclip \
  HOST=0.0.0.0 \
  PORT=3100 \
  SERVE_UI=true \
  PAPERCLIP_HOME=/paperclip \
  PAPERCLIP_INSTANCE_ID=default \
  PAPERCLIP_BUILD_VERSION=${PAPERCLIP_BUILD_VERSION} \
  PAPERCLIP_BUILD_COMMIT=${PAPERCLIP_BUILD_COMMIT} \
  PAPERCLIP_VERSION=${PAPERCLIP_VERSION} \
  FLUX_IMAGE_VERSION=${FLUX_IMAGE_VERSION} \
  USER_UID=1000 \
  USER_GID=1000 \
  PAPERCLIP_CONFIG=/paperclip/instances/default/config.json \
  PAPERCLIP_DEPLOYMENT_MODE=authenticated \
  PAPERCLIP_DEPLOYMENT_EXPOSURE=public \
  PAPERCLIP_TELEMETRY_DISABLED=1 \
  OPENCODE_ALLOW_ALL_MODELS=true \
  GEMINI_SANDBOX=false

EXPOSE 3100
ENTRYPOINT ["/usr/bin/tini", "-s", "--", "flux-start.sh"]
CMD ["node", "server/dist-runtime/index.mjs"]
