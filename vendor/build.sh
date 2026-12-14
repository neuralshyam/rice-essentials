#!/usr/bin/env bash
# vendor/build.sh — build ONE tool (or all) for the CURRENT target and emit
# dist/<asset> + dist/<asset>.sha256. This is the CI entry point and the
# last-resort path in install.sh.
#
#   ./vendor/build.sh cliphist        # build one tool for this distro/arch
#   ./vendor/build.sh all             # build every tool in tools.conf
#   ./vendor/build.sh --check TOOL    # report missing build deps, no build
#
# Build deps are REQUIRED to be pre-installed (no auto-install, by design).
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=vendor/common.sh
. "$HERE/common.sh"
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:${PKG_CONFIG_PATH:-}"
m3_target

DIST="$HERE/dist"
mkdir -p "$DIST"
WORK_ROOT="${M3_BUILD_DIR:-$(mktemp -d)}"

say(){ printf '  \033[1m·\033[0m %s\n' "$*"; }
fail(){ printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }
need_cmd(){ command -v "$1" >/dev/null 2>&1 || fail "missing build tool: $1"; }
need_pc(){ pkg-config --exists "$1" 2>/dev/null; }

deps_for(){ # build_kind -> verifies deps; exits nonzero with a message if missing
  case "$1" in
    go)         need_cmd go;;
    rust|rust-gtk4)
                need_cmd cargo; need_cmd rustc; need_cmd pkg-config
                need_pc gtk4 || fail "missing lib: gtk4 (pkg-config)"
                if [[ "$1" == rust-gtk4 ]]; then
                  need_pc gtk4-layer-shell-0 || need_pc gtk4-layer-shell || fail "missing lib: gtk4-layer-shell"
                fi;;
    c-gtk3)     need_cmd meson; need_cmd ninja; need_cmd pkg-config; need_pc gtk+-3.0 || fail "missing lib: gtk3";;
    c-wlroots)  need_cmd meson; need_cmd ninja; need_cmd pkg-config
                local wv
                case "${SWAYFX_REF:-0.4}" in
                  0.6.*) wv=0.20;; 0.5.3*) wv=0.19;; 0.5.*) wv=0.18;; *) wv=0.17;;
                esac
                pkg-config --exists "wlroots-$wv" || pkg-config --exists wlroots                   || fail "missing lib: wlroots-$wv";;
    data)       need_cmd curl; need_cmd tar;;
    *)          fail "unknown build_kind: $1";;
  esac
}

# bundle shared libs the tool pulls from /usr/local/lib (e.g. gtk4-layer-shell,
# a source-built wlroots) so the prebuilt is self-contained on the target.
bundle_libs(){
  local out="$1" f dep base
  mkdir -p "$out/lib"
  while IFS= read -r f; do
    while IFS= read -r dep; do
      [[ "$dep" == /usr/local/lib/* ]] || continue
      base=$(basename "$dep")
      [[ -e "$out/lib/$base" ]] && continue
      cp -L "$dep" "$out/lib/$base" 2>/dev/null && say "bundled $base"
    done < <(ldd "$f" 2>/dev/null | awk '/=>/{print $3}')
  done < <(find "$out" -maxdepth 1 -type f -perm -u+x)
  rmdir "$out/lib" 2>/dev/null || true
}

build_one(){
  local tool="$1" row bin kind native upstream bkind
  row=$(m3_tool_row "$tool") || fail "unknown tool '$tool' (see vendor/tools.conf)"
  IFS='|' read -r tool bin kind native upstream bkind <<<"$row"
  say "$tool  [$bkind] -> $M3_FAMILY/$M3_TOKEN/$M3_ARCH"

  if [[ "${CHECK_ONLY:-0}" == 1 ]]; then deps_for "$bkind"; say "deps OK for $tool"; return 0; fi
  deps_for "$bkind"

  local w="$WORK_ROOT/$tool" out="$WORK_ROOT/$tool.out"
  rm -rf "$w" "$out"; mkdir -p "$out"
  local m3branch=""; [[ "$tool" == swayfx ]] && m3branch="${SWAYFX_REF:-0.4}"
  local m3clone=(--depth 1)
  if [[ -n "$m3branch" ]]; then m3clone+=(--branch "$m3branch"); fi

  case "$bkind" in
    go)
      git clone "${m3clone[@]}" "$upstream" "$w"
      ( cd "$w" && go build -trimpath -ldflags "-s -w" -o "$out/$bin" . );;
    rust|rust-gtk4)
      git clone "${m3clone[@]}" "$upstream" "$w"
      ( cd "$w" && cargo build --release )
      local f
      for f in "$w"/target/release/*; do
        [[ -f "$f" && -x "$f" && "$f" != *.so && "$f" != *.d ]] || continue
        case "$(basename "$f")" in *.so.*|*.rlib|*.d|*.rmeta) continue;; esac
        cp "$f" "$out/"
      done
      [[ -x "$out/$bin" ]] || fail "$tool: expected binary '$bin' not built";;
    c-gtk3|c-wlroots)
      git clone "${m3clone[@]}" "$upstream" "$w"
      ( cd "$w" && meson setup build --buildtype=release >/dev/null && ninja -C build )
      cp "$w/build/$bin" "$out/" || fail "$tool: expected '$bin' at build/$bin";;
    data)
      local api url
      api=$(curl -fsSL "https://api.github.com/repos/${upstream#https://github.com/}/releases/latest")
      url=$(printf '%s' "$api" | grep -oE '"browser_download_url":[[:space:]]*"[^"]*Modern-Classic[^"]*\.tar\.gz"' | sed -E 's/.*"(https[^"]+)".*/\1/' | head -n1)
      [[ -n "$url" ]] || fail "$tool: no Modern-Classic .tar.gz release asset found"
      curl -fsSL -o "$w/data.tar.gz" "$url"
      tar -C "$out" -xzf "$w/data.tar.gz";;
  esac

  local asset; asset=$(m3_asset "$tool")
  bundle_libs "$out"
  tar -C "$out" -czf "$DIST/$asset" .
  ( cd "$DIST" && sha256sum "$asset" > "$asset.sha256" )
  say "wrote dist/$asset"
}

CHECK_ONLY=0
args=("$@")
[[ "${1:-}" == "--check" ]] && { CHECK_ONLY=1; shift; args=("$@"); }

if [[ "${args[0]:-}" == "all" ]]; then
  mapfile -t TOOLS < <(awk -F'|' '$1 !~ /^[[:space:]]*#/ && NF>=6 {print $1}' "$M3_TOOLS_CONF")
  for t in "${TOOLS[@]}"; do build_one "$t"; done
  # merge per-asset sums into one file (CI uploads both)
  ( cd "$DIST" && : > sha256sums.txt && cat ./*.sha256 >> sha256sums.txt 2>/dev/null || true )
  say "wrote dist/sha256sums.txt"
else
  [[ -n "${1:-}" ]] || fail "usage: build.sh <tool|all> | --check <tool>"
  build_one "$1"
fi
