#!/bin/sh
# Flux start: store the owner invite in the background, then hand over to the
# upstream entrypoint unchanged. tini (PID 1) reaps the background job.
set -e

# On Flux the database is the app's own flux-pg-cluster component, so the app
# spec carries only its password (the component's POSTGRES_SUPERUSER_PASSWORD)
# and the address is built here, percent-encoded. DATABASE_URL, when set, wins.
if [ -z "${DATABASE_URL:-}" ] && [ -n "${POSTGRES_PASSWORD:-}" ]; then
  DATABASE_URL="$(node -e '
    const e = process.env, enc = encodeURIComponent;
    const host = e.POSTGRES_HOST || "pgcluster", port = e.POSTGRES_PORT || "5433";
    console.log(`postgresql://${enc(e.POSTGRES_USER || "postgres")}:${enc(e.POSTGRES_PASSWORD)}@${host}:${port}/${enc(e.POSTGRES_DB || "paperclip")}`);
  ')"
  export DATABASE_URL
fi

node /usr/local/lib/paperclip-flux/flux-bootstrap.mjs &
exec docker-entrypoint.sh "$@"
