#!/usr/bin/env bash
set -euo pipefail

BLOOD="${BLOOD:-$HOME/.blood/toolchains/v0.0.24/blood}"
if [ ! -x "$BLOOD" ]; then
    BLOOD="$(command -v blood)"
fi

if [ -z "${BLOOD_CC:-}" ]; then
    if [ -x /home/postgres/.local/opt/blood-env/clang ]; then
        BLOOD_CC=/home/postgres/.local/opt/blood-env/clang
    else
        BLOOD_CC="$(command -v clang)"
    fi
fi

export BLOOD_CC
exec "$BLOOD" "$@"
