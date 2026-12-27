#!/usr/bin/env bash
# Full local gate: check, lint, build both binaries and run the proofs.
set -euo pipefail
cd "$(dirname "$0")"

./tools/blood.sh check .
./tools/blood.sh lint .

mkdir -p build
./tools/blood.sh build --release --opt 3 --lto thin seeker_cli.main -o build/bloodseeker
./tools/blood.sh build --release seeker_tear.main -o build/bloodseeker-tear

./build/bloodseeker version
./build/bloodseeker-tear --self-check

proof_dir="$(mktemp -d)"
trap 'rm -rf "$proof_dir"' EXIT
./build/bloodseeker proof-suite "$proof_dir"
