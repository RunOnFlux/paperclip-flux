#!/usr/bin/env bash
# Image test: first boot against PostgreSQL, owner invite, restart.
#   tests/image-test.sh <image> [postgres-image]
# Creates and removes only the resources it names (prefix pcft-).
set -euo pipefail

IMAGE="${1:?usage: image-test.sh <image> [postgres-image]}"
# PostgreSQL 15 is the floor: migrations use NULLS NOT DISTINCT, which 14 rejects.
PG_IMAGE="${2:-postgres:15-alpine}"
# The host port must equal the container port (3100): Better Auth rejects a
# sign-up whose Origin port differs from the one the server sees.
NET=pcft-net PG=pcft-pg APP=pcft-app VOL=pcft-data PORT="${PCFT_PORT:-3100}"
BASE="http://localhost:${PORT}"

cleanup() {
  docker rm -f "$APP" "$PG" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  docker volume rm "$VOL" >/dev/null 2>&1 || true
}
fail() { echo "FAIL: $*" >&2; docker logs "$APP" 2>&1 | tail -40 >&2 || true; exit 1; }
trap cleanup EXIT
cleanup

hex() { node -e "console.log(require('crypto').randomBytes($1).toString('hex'))"; }
TOKEN="pcp_bootstrap_$(hex 24)"
health() { curl -fsS "$BASE/api/health"; }
field() { node -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>console.log(JSON.parse(s)[process.argv[1]]))" "$1"; }

docker network create "$NET" >/dev/null
docker volume create "$VOL" >/dev/null
# A password that only works percent-encoded. The app gets POSTGRES_PASSWORD, as
# on Flux, and flux-start.sh builds DATABASE_URL from it.
PG_PASSWORD='p@ss:w/rd%#1'
docker run -d --name "$PG" --network "$NET" -e POSTGRES_USER=paperclip -e POSTGRES_PASSWORD="$PG_PASSWORD" \
  -e POSTGRES_DB=paperclip "$PG_IMAGE" >/dev/null
for _ in $(seq 1 60); do docker exec "$PG" pg_isready -U paperclip -q 2>/dev/null && break; sleep 1; done
sleep 3
echo "PostgreSQL $(docker exec "$PG" psql -U paperclip -tAc 'show server_version')"

start_app() {
  docker run -d --name "$APP" --network "$NET" -p "$PORT:3100" -v "$VOL:/paperclip" \
    -e POSTGRES_PASSWORD="$PG_PASSWORD" -e POSTGRES_USER=paperclip -e POSTGRES_HOST="$PG" -e POSTGRES_PORT=5432 \
    -e PAPERCLIP_PUBLIC_URL="$BASE" \
    -e BETTER_AUTH_SECRET="$AUTH_SECRET" \
    -e PAPERCLIP_TOOL_ACTION_SIGNING_SECRET="$SIGN_SECRET" \
    -e PAPERCLIP_SECRETS_MASTER_KEY="$MASTER_KEY" \
    -e PAPERCLIP_BOOTSTRAP_TOKEN="$TOKEN" \
    "$IMAGE" >/dev/null
}
wait_log() {
  for _ in $(seq 1 200); do
    docker logs "$APP" 2>&1 | grep -q "$1" && return 0
    [ "$(docker inspect -f '{{.State.Running}}' "$APP")" = true ] || fail "container exited"
    sleep 3
  done
  fail "timed out waiting for: $1"
}
AUTH_SECRET="$(hex 32)" SIGN_SECRET="$(hex 32)" MASTER_KEY="$(hex 32)"

start_app
wait_log "flux-bootstrap: owner invite stored"
[ "$(health | field bootstrapStatus)" = bootstrap_pending ] || fail "expected bootstrap_pending"
echo "ok: first boot, owner invite stored"

H=(-H "Origin: $BASE" -H "Content-Type: application/json")
jar="$(mktemp -d)"
curl -fsS -c "$jar/a" "${H[@]}" -d '{"email":"stranger@example.com","password":"Stranger-pass-123","name":"S"}' \
  "$BASE/api/auth/sign-up/email" >/dev/null
code=$(curl -s -o /dev/null -w '%{http_code}' -b "$jar/a" "${H[@]}" -d '{"requestType":"human"}' \
  "$BASE/api/invites/pcp_bootstrap_$(hex 24)/accept")
[ "$code" = 404 ] || fail "a wrong token returned $code"
[ "$(curl -fsS -b "$jar/a" "$BASE/api/companies")" = "[]" ] || fail "a stranger sees companies"
echo "ok: a stranger can sign up but gets nothing"

curl -fsS -c "$jar/o" "${H[@]}" -d '{"email":"owner@example.com","password":"Owner-pass-12345","name":"Owner"}' \
  "$BASE/api/auth/sign-up/email" >/dev/null
curl -fsS -b "$jar/o" "${H[@]}" -d '{"requestType":"human"}' "$BASE/api/invites/$TOKEN/accept" \
  | grep -q '"bootstrapAccepted":true' || fail "owner could not accept the invite"
[ "$(health | field bootstrapStatus)" = ready ] || fail "expected ready after the owner accepted"
code=$(curl -s -o /dev/null -w '%{http_code}' -b "$jar/a" "${H[@]}" -d '{"requestType":"human"}' \
  "$BASE/api/invites/$TOKEN/accept")
[ "$code" = 404 ] || fail "the used token still works ($code)"
echo "ok: owner became admin, the token is spent"

docker restart -t 90 "$APP" >/dev/null
wait_log "flux-bootstrap: bootstrap status is ready"
echo "ok: restart keeps the instance and leaves it alone"

docker exec -u node "$APP" sh -c 'claude --version && codex --version && git --version' >/dev/null \
  || fail "agent CLIs do not run"
echo "ok: claude, codex and git run"
rm -rf "$jar"
echo "PASS"
