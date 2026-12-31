#!/usr/bin/env bash
# Reproducible toolchain. Builds from pinned sources because GitHub release binaries may be blocked in cloud sandboxes.
# First run compiles for several minutes; later runs are no-ops.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD; bin=$root/.tools/bin; src=$root/.tools/src; mkdir -p "$bin" "$src"
export PATH="$bin:$HOME/.cargo/bin:$PATH"
LUAU_REV=658989e5a686c2983fc47bbf28c20a4733aef232
LSP_REV=29f63f63672b73760fbb3ce3f41d66d19260ea96

fetch() { # url rev dir
	[ -d "$3/.git" ] && [ "$(git -C "$3" rev-parse HEAD)" = "$2" ] && return
	mkdir -p "$3"; git -C "$3" init -q; git -C "$3" remote add origin "$1" 2>/dev/null || true
	git -C "$3" fetch -q --depth 1 origin "$2"; git -C "$3" checkout -q FETCH_HEAD
}
if [ ! -x "$bin/luau-analyze" ]; then
	fetch https://github.com/luau-lang/luau "$LUAU_REV" "$src/luau"
	cmake -S "$src/luau" -B "$src/luau/build" -DCMAKE_BUILD_TYPE=Release -DLUAU_BUILD_TESTS=OFF >/dev/null
	cmake --build "$src/luau/build" --target Luau.Repl.CLI Luau.Analyze.CLI -j"$(nproc)"
	cp "$src/luau/build/luau" "$src/luau/build/luau-analyze" "$bin/"
fi
if [ ! -x "$bin/luau-lsp" ]; then
	fetch https://github.com/JohnnyMorganz/luau-lsp "$LSP_REV" "$src/luau-lsp"
	git -C "$src/luau-lsp" submodule update -q --init --recursive --depth 1
	cmake -S "$src/luau-lsp" -B "$src/luau-lsp/build" -DCMAKE_BUILD_TYPE=Release -DLSP_WERROR=OFF >/dev/null # GCC reports a false maybe-uninitialized
	cmake --build "$src/luau-lsp/build" --target Luau.LanguageServer.CLI -j"$(nproc)"
	cp "$src/luau-lsp/build/luau-lsp" "$bin/"
	cp "$src/luau-lsp/scripts/globalTypes.d.luau" .tools/globalTypes.d.luau
fi
command -v rojo >/dev/null || cargo install rojo --version 7.8.1 --locked
command -v stylua >/dev/null || cargo install stylua --version 2.7.0 --locked --features luau
command -v selene >/dev/null || cargo install selene --version 0.33.0 --locked
echo "toolchain ready"
