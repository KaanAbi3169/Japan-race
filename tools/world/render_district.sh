#!/usr/bin/env bash
# Renders docs/world-design/first-district.svg from the road data, and the PNG next to it if Chrome is installed.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/.tools/bin:$PATH"
target=$PWD/docs/world-design/first-district
luau tools/world/render_district.luau >"$target.svg"
chrome=$(command -v google-chrome || command -v chromium || true)
if [ -n "$chrome" ]; then
	"$chrome" --headless --no-sandbox --disable-gpu --hide-scrollbars --screenshot="$target.png" \
		--window-size=1500,1850 "file://$target.svg" >/dev/null 2>&1
else
	echo "no Chrome found: only the SVG was written" >&2
fi
