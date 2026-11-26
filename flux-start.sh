#!/bin/sh
# Flux start: store the owner invite in the background, then hand over to the
# upstream entrypoint unchanged. tini (PID 1) reaps the background job.
set -e
node /usr/local/lib/paperclip-flux/flux-bootstrap.mjs &
exec docker-entrypoint.sh "$@"
