#!/usr/bin/env bash
# Draws signals, a level crossing with the train and the vehicle kinds into build/traffic (PNG), in the built town.
# Needs python3 with numpy and Pillow. usage: tools/world/render_traffic.sh [view ...]
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/.tools/bin:$PATH"
mkdir -p build/traffic
{
	luau -O2 --codegen tools/world/render_town.luau -a scene | grep -v '^V '
	luau -O2 --codegen tools/world/render_traffic.luau
} >build/traffic/scene.txt
if [ $# = 0 ]; then
	mapfile -t views < <(awk '$1 == "V" { print $2 }' build/traffic/scene.txt)
	set -- "${views[@]}"
fi
python3 tools/world/render_town.py build/traffic/scene.txt build/traffic "$@"
