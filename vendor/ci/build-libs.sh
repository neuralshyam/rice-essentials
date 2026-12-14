#!/usr/bin/env bash
# vendor/ci/build-libs.sh — make shared libs available, then pick the newest
# swayfx tag this distro can build and build its matching wlroots. Exports
# SWAYFX_REF for build.sh. Bundling happens later in build.sh (ldd -> /usr/local).
set -euo pipefail

SUDO=""; [[ $EUID -ne 0 ]] && SUDO=sudo
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:${PKG_CONFIG_PATH:-}"

say(){ printf '  · %s\n' "$*"; }
have_pc(){ pkg-config --exists "$1" 2>/dev/null; }
ver(){ pkg-config --modversion "$1" 2>/dev/null || echo 0; }
ge(){ # ge A B -> true if A >= B
  [[ -n "${1:-}" ]] || return 1
  [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | tail -1)" == "$1" ]]
}
meson_build(){ local src="$1" b="$2"; shift 2
  meson setup "$b" "$src" --prefix=/usr/local --libdir=/usr/local/lib --buildtype=release "$@"
  ninja -C "$b"; $SUDO ninja -C "$b" install; $SUDO ldconfig; }

# ── base libs ──────────────────────────────────────────────────────────
if have_pc libdisplay-info; then say "libdisplay-info: present"; else
  say "libdisplay-info: building from source"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/emersion/libdisplay-info "$w/src"
  meson_build "$w/src" "$w/b"; fi

if have_pc gtk4-layer-shell || have_pc gtk4-layer-shell-0; then say "gtk4-layer-shell: present"; else
  say "gtk4-layer-shell: building from source"; w=$(mktemp -d)
  git clone --depth 1 https://github.com/wmww/gtk4-layer-shell "$w/src"
  meson_build "$w/src" "$w/b" -Dvapi=false -Dintrospection=false -Dsmoke-tests=false; fi

# ── raise the wayland stack to swayfx 0.4's minimum if needed ──────────
if ! ge "$(ver wayland-protocols)" 1.24; then
  say "wayland-protocols: building from source"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/wayland/wayland-protocols "$w/src"
  meson_build "$w/src" "$w/b" -Dtests=false; fi

if ! ge "$(ver libinput)" 1.21; then
  say "libinput: building from source"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/libinput/libinput "$w/src"
  meson_build "$w/src" "$w/b" -Dtests=false -Ddocumentation=false -Dlibwacom=false; fi

if ! ge "$(ver wayland-server)" 1.22; then
  say "wayland: building from source"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/wayland/wayland "$w/src"
  meson_build "$w/src" "$w/b" -Ddocumentation=false -Dtests=false; fi

# ── choose newest buildable swayfx tag ─────────────────────────────────
wpt=$(ver wayland-protocols); li=$(ver libinput); ws=$(ver wayland-server)
say "have: wayland-protocols=$wpt libinput=$li wayland-server=$ws"
if   ge "$wpt" 1.41 && ge "$li" 1.26 && ge "$ws" 1.24;   then REF=0.6.1
elif ge "$wpt" 1.31 && ge "$li" 1.26 && ge "$ws" 1.23.1; then REF=0.5.3
elif ge "$wpt" 1.31 && ge "$li" 1.26 && ge "$ws" 1.23;   then REF=0.5.1
elif ge "$wpt" 1.24 && ge "$li" 1.21 && ge "$ws" 1.22;   then REF=0.4
else REF=0.4; say "WARNING: stack below swayfx 0.4 minimum; build may fail"; fi
say "chosen swayfx: $REF"
[[ -n "${GITHUB_ENV:-}" ]] && echo "SWAYFX_REF=$REF" >> "$GITHUB_ENV"
export SWAYFX_REF="$REF"

# ── build matching wlroots (version from swayfx's meson) ───────────────
case "$REF" in 0.6.*) WV=0.20;; 0.5.3*) WV=0.19;; 0.5.*) WV=0.18;; *) WV=0.17;; esac
if pkg-config --exists "wlroots-$WV"; then
  say "wlroots-$WV: present"
else
  say "wlroots: building from source"; w=$(mktemp -d)
  git clone --depth 1 --branch "$REF" https://github.com/WillPower3309/swayfx "$w/swayfx"
  wref=$(grep -oE "wlroots-[0-9]+\.[0-9]+" "$w/swayfx/meson.build" | head -1 | sed 's/wlroots-//'); wref=${wref:-0.20}
  say "wlroots: swayfx $REF needs ~$wref"
  if ! git clone --depth 1 --branch "$wref" https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/wlroots" 2>/dev/null; then
    git clone --depth 1 https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/wlroots"
    git -C "$w/wlroots" checkout "$wref" 2>/dev/null || true; fi
  meson_build "$w/wlroots" "$w/wb" -Dexamples=false -Dlibliftoff=disabled
fi

say "shared libs ready (swayfx $REF)"
