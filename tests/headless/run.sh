#!/usr/bin/env bash
# Headless smoke test: executes the server and client code against a stand-in for the Roblox API.
# This is NOT Roblox Studio and NOT a device test. Usage: tests/headless/run.sh [scenario ... | 1/3 for a third of them]
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/.tools/bin:$HOME/.cargo/bin:$PATH"
out=build/headless/${HEADLESS_NAME:-main}
python3 tests/headless/build.py --root "${HEADLESS_ROOT:-.}" --out "$out"
cd "$out"
exec luau -O2 --codegen main.luau -a "$@"
