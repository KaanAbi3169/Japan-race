#!/usr/bin/env bash
# Exports all vehicle data (data/**, src/vehicles/PerformanceData.luau) from the Luau sources.
# Usage: tools/export_vehicle_data.sh          write the files
#        tools/export_vehicle_data.sh --check  fail if the files in the tree are out of date
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PWD/.tools/bin:$HOME/.cargo/bin:$PATH"
mode=${1:-write}
case "$mode" in write | --check) ;; *) echo "usage: $0 [--check]" >&2; exit 2 ;; esac

out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
mkdir -p "$out/tree/data/vehicles" "$out/tree/data/schema" "$out/tree/src/vehicles"
luau -O2 --codegen tools/export_vehicle_data.luau >"$out/stream"
awk -v root="$out/tree/" '/^=== /{ if (f) close(f); f = root substr($0, 5); next } { print > f }' "$out/stream"

status=0
while IFS= read -r file; do
	if [ "$mode" = --check ]; then
		if ! diff -u "$file" "$out/tree/$file" >"$out/diff" 2>&1; then
			echo "DRIFT $file"; head -n 20 "$out/diff"; status=1
		fi
	else
		mkdir -p "$(dirname "$file")"; cp "$out/tree/$file" "$file"; echo "wrote $file"
	fi
done < <(cd "$out/tree" && find . -type f | sed 's|^\./||' | sort)

# JSON files of cars that no longer exist
for file in data/vehicles/*.json; do
	[ -e "$out/tree/$file" ] && continue
	echo "STALE $file"; [ "$mode" = --check ] && status=1
done
[ $status = 0 ] || echo "Run tools/export_vehicle_data.sh and commit the result."
exit $status
