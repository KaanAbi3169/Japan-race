#!/usr/bin/env bash
# Runs world_traffic_view.luau: traffic parts against the stand-in for the Roblox API. NOT Roblox Studio.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.tools/bin:$HOME/.cargo/bin:$PATH"
out=build/headless/traffic-view
python3 tests/headless/build.py --root . --out "$out"
sed 's#^require(".*/smoke")(#require("../../../tests/world_traffic_view")(#' "$out/main.luau" >"$out/view.luau"
grep -q world_traffic_view "$out/view.luau"
cd "$out"
exec luau -O2 --codegen view.luau
