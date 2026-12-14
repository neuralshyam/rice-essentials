#!/usr/bin/env bash
# vendor/bundle.sh — build every rice tool and assemble ONE self-contained,
# distro-agnostic bundle for the current arch:
#
#   dist/m3-tools-<arch>.tar.gz
#     bin/   cliphist tuigreet wlogout swayosd-* sway swaybar swaymsg swaynag
#     lib/   only the libs WE built into /usr/local (wayland, libinput, wlroots,
#            gtk4-layer-shell, libdisplay-info, ...)
#     share/ Bibata cursor icons, ...
#
# Every ELF is RPATH'd to $ORIGIN/../lib, so the bundle needs no wrappers and no
# LD_LIBRARY_PATH. The host supplies glibc + the GPU stack (Mesa/GBM/EGL/drm).
# Built once on the Debian 11 baseline => glibc >=2.31 forward-compatible.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
ARCH=$(uname -m)
REF="${SWAYFX_REF:-${M3_PIN_SWAYFX:-0.4}}"
DIST="$ROOT/vendor/dist"
STAGE="$ROOT/vendor/.stage"
BUNDLE="$ROOT/vendor/.bundle"
mkdir -p "$DIST"; rm -rf "$STAGE" "$BUNDLE"
mkdir -p "$BUNDLE/bin" "$BUNDLE/lib" "$BUNDLE/share"

say(){ printf '  \033[1m·\033[0m %s\n' "$*"; }
die(){ printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }
is_elf(){ file -b "$1" 2>/dev/null | grep -q '^ELF'; }
clone(){ git clone --depth 1 ${2:+--branch "$2"} "$1" "$3"; }

# ── per-tool builds (static, or linked against /usr/local libs) ────────
build_cliphist(){
  local w="$STAGE/cliphist"; say "cliphist (go, static)"
  clone https://github.com/sentriz/cliphist "" "$w"
  ( cd "$w" && CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o "$BUNDLE/bin/cliphist" . )
}
build_tuigreet(){
  local w="$STAGE/tuigreet"; say "tuigreet (rust)"
  clone https://github.com/apognu/tuigreet "" "$w"
  ( cd "$w" && cargo build --release )
  cp "$w/target/release/tuigreet" "$BUNDLE/bin/"
}
build_swayosd(){
  local w="$STAGE/swayosd" f; say "swayosd (rust-gtk4)"
  clone https://github.com/ErikReider/SwayOSD "" "$w"
  ( cd "$w" && cargo build --release )
  for f in "$w"/target/release/swayosd*; do
    [[ -f "$f" && -x "$f" && "$f" != *.so && "$f" != *.d ]] || continue
    cp "$f" "$BUNDLE/bin/"
  done
}
build_wlogout(){
  local w="$STAGE/wlogout"; say "wlogout (c-gtk3)"
  clone https://github.com/ArtsyMacaw/wlogout "" "$w"
  ( cd "$w" && meson setup build --prefix=/usr --buildtype=release >/dev/null && ninja -C build >/dev/null )
  cp "$w/build/wlogout" "$BUNDLE/bin/"
}
build_swayfx(){
  local w="$STAGE/swayfx"; say "swayfx $REF (sway + swaybar/swaymsg/swaynag)"
  clone https://github.com/WillPower3309/swayfx "$REF" "$w"
  ( cd "$w" && meson setup build --prefix=/usr --buildtype=release >/dev/null \
      && ninja -C build >/dev/null && DESTDIR="$STAGE/swayfx-install" ninja -C build install >/dev/null )
  cp "$STAGE/swayfx-install/usr/bin/"* "$BUNDLE/bin/" 2>/dev/null || die "swayfx: no binaries installed"
}
build_bibata(){
  local w="$STAGE/bibata" api url; say "bibata cursor (data)"
  api=$(curl -fsSL "https://api.github.com/repos/ful1e5/Bibata_Cursor/releases/latest")
  url=$(printf '%s' "$api" | grep -oE '"browser_download_url":[[:space:]]*"[^"]*Modern-Classic[^"]*\.tar\.gz"' \
        | sed -E 's/.*"(https[^"]+)".*/\1/' | head -n1)
  [[ -n "$url" ]] || die "bibata: no Modern-Classic .tar.gz asset"
  mkdir -p "$w"; curl -fsSL -o "$w/b.tgz" "$url"
  local d="$BUNDLE/share/icons"; mkdir -p "$d"; tar -C "$d" -xzf "$w/b.tgz"
}

# ── bundle our /usr/local libs that the binaries pull in ───────────────
bundle_libs(){
  local f dep base n=0
  while IFS= read -r f; do
    while IFS= read -r dep; do
      [[ "$dep" == /usr/local/lib/* ]] || continue
      base=$(basename "$dep")
      [[ -e "$BUNDLE/lib/$base" ]] && continue
      cp -L "$dep" "$BUNDLE/lib/$base" && n=$((n+1))
    done < <(ldd "$f" 2>/dev/null | awk '/=>/{print $3}')
  done < <(find "$BUNDLE/bin" -type f -perm -u+x)
  say "bundled $n lib(s) from /usr/local"
}

# ── RPATH: bin -> ../lib ; lib -> . (resolves siblings, no wrappers) ────
fix_rpath(){
  require_patchelf=0
  command -v patchelf >/dev/null || die "patchelf missing"
  local f
  for f in "$BUNDLE"/bin/*; do
    [[ -f "$f" ]] && is_elf "$f" || continue
    ldd "$f" >/dev/null 2>&1 || continue   # skip static binaries (e.g. cliphist/go)
    patchelf --set-rpath '$ORIGIN/../lib' "$f"
  done
  for f in "$BUNDLE"/lib/*; do
    [[ -f "$f" ]] && is_elf "$f" && patchelf --set-rpath '$ORIGIN' "$f" || true
  done
}

main(){
  build_cliphist
  build_tuigreet
  build_swayosd
  build_wlogout
  build_swayfx
  build_bibata
  bundle_libs
  fix_rpath

  local asset="m3-tools-$ARCH.tar.gz"
  printf 'arch=%s\nswayfx=%s\nbuilt=%s\n' "$ARCH" "$REF" "$(date -u +%FT%TZ)" > "$BUNDLE/MANIFEST"
  ( cd "$BUNDLE" && tar -czf "$DIST/$asset" . )
  ( cd "$DIST" && sha256sum "$asset" > "$asset.sha256" )
  say "wrote dist/$asset ($(du -h "$DIST/$asset" | cut -f1))"
}
main "$@"
