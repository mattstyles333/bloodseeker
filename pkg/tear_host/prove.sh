#!/usr/bin/env bash
# Builds bloodseeker-tear, runs its self-check, proves the planted bugs are caught and,
# when @anomaly/tear@0.4.0 is installed (TEAR=path/to/tear), runs it too.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/build/bloodseeker-tear"
mkdir -p "$ROOT/build"

cd "$ROOT"
./tools/blood.sh build seeker_tear.main -o "$OUT"
"$OUT" --self-check

for bug in ghost_delete skip_occ raft_double_vote; do
    rc=0
    "$OUT" --self-check --bug "$bug" || rc=$?
    if [[ "$rc" -ne 1 ]]; then
        echo "error: planted bug $bug was not caught (exit $rc)" >&2
        exit 1
    fi
done

TEAR="${TEAR:-$(command -v tear || true)}"
if [[ -z "$TEAR" ]]; then
    echo "note: @anomaly/tear not installed; self-check only"
    exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
"$TEAR" test --host "$OUT" --runs 200 --seed 1
