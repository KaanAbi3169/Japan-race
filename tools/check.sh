#!/usr/bin/env bash
# Runs every offline check; independent stages run in parallel. Usage: tools/check.sh [light]
# light: types, format, lint and build only, for changes of documents, records and studio tools
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.tools/bin:$HOME/.cargo/bin:$PATH"
out=build/check; rm -rf "$out"; mkdir -p "$out"
jobs_max=${JOBS:-3}

stage() { # name, command...
	local name=$1; shift
	"$@" >"$out/$name.log" 2>&1; echo $? >"$out/$name.code"
}
pure=(src/core src/shared src/physics src/vehicles src/damage src/profile src/race src/world src/network tests benchmarks)
pure_existing=(); for d in "${pure[@]}"; do compgen -G "$d/**" >/dev/null && pure_existing+=("$d"); done

stage types-pure luau-analyze "${pure_existing[@]}" &
stage format stylua --check src tests benchmarks &
stage lint selene src &
if [ -f default.project.json ]; then
	stage build bash -c 'rojo sourcemap default.project.json -o sourcemap.json && rojo build default.project.json -o build/redline.rbxl && luau-lsp analyze --definitions=.tools/globalTypes.d.luau --sourcemap=sourcemap.json --no-strict-dm-types --ignore="src/roblox/meshes/**" src/client src/server src/roblox' &
fi
if [ "${1:-}" != light ]; then
for i in 1 2 3; do
	HEADLESS_NAME=part$i stage headless-$i tests/headless/run.sh $i/3 &
done
if [ -f tests/world_traffic_view.sh ]; then
	stage traffic-view tests/world_traffic_view.sh &
fi
fi
wait
export out
[ "${1:-}" = light ] || printf '%s\n' tests/*.spec.luau | xargs -P "$jobs_max" -I{} bash -c \
	'n=test-$(basename {} .spec.luau); luau -O2 --codegen {} >"$out/$n.log" 2>&1; echo $? >"$out/$n.code"'

status=0
for code in "$out"/*.code; do
	name=$(basename "$code" .code)
	if [ "$(cat "$code")" = 0 ]; then
		echo "PASS $name $(grep -h '^RESULT' "$out/$name.log" || true)"
	else
		status=1; echo "FAIL $name"; tail -n 40 "$out/$name.log"
	fi
done
exit $status
