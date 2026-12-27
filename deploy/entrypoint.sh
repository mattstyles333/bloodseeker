#!/bin/sh
# One glibc malloc arena per CPU, at least 4. The glibc default (8 per CPU) roughly doubles
# memory left after a reindex; a fixed low cap slows parallel bulk on many-core hosts.
set -eu
if [ -z "${MALLOC_ARENA_MAX:-}" ]; then
    cpus="$(nproc)"
    [ "$cpus" -ge 4 ] || cpus=4
    export MALLOC_ARENA_MAX="$cpus"
fi
exec /usr/local/bin/bloodseeker server "$@"
