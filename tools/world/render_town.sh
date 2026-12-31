#!/usr/bin/env bash
# Draws the built town into build/town: a plan and street views (PNG). Needs python3 with numpy and Pillow.
# usage: tools/world/render_town.sh [view ...]   e.g. plan station_avenue shop
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/.tools/bin:$PATH"
mkdir -p build/town
luau -O2 --codegen tools/world/render_town.luau -a scene >build/town/scene.txt
python3 tools/world/render_town.py build/town/scene.txt build/town "$@"
