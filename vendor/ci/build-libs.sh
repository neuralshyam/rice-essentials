#!/usr/bin/env bash
# vendor/ci/build-libs.sh — one env only: Debian 11 baseline. Builds exactly the
# shared libs the pinned swayfx needs, into /usr/local. The bundle step copies
# those /usr/local libs in; every other lib (glibc, GPU) comes from the host.
set -euo pipefail

SUDO=""; [[ $EUID -ne 0 ]] && SUDO=sudo
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:${PKG_CONFIG_PATH:-}"

# Pinned compositor: swayfx 0.4 (wlroots 0.17) — newest whose runtime ABI still
# fits a Debian-11-era GPU stack while running on every newer distro.
PIN="${M3_PIN_SWAYFX:-0.4}"
case "$PIN" in
  0.6.1) MIN_WPT=1.41; MIN_LI=1.26; MIN_WS=1.24;;
  0.5.3) MIN_WPT=1.31; MIN_LI=1.26; MIN_WS=1.23.1;;
  0.5.1) MIN_WPT=1.31; MIN_LI=1.26; MIN_WS=1.23;;
  *)     MIN_WPT=1.24; MIN_LI=1.21; MIN_WS=1.22;;
esac

say(){ printf '  · %s\n' "$*"; }
have_pc(){ pkg-config --exists "$1" 2>/dev/null; }
ver(){ pkg-config --modversion "$1" 2>/dev/null || echo 0; }
ge(){ [[ -n "${1:-}" ]] || return 1; [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | tail -1)" == "$1" ]]; }
meson_setup(){ local src="$1" b="$2"; shift 2
  meson setup "$b" "$src" --prefix=/usr/local --libdir=/usr/local/lib --buildtype=release "$@"; }
meson_finish(){ local b="$1"; ninja -C "$b"; $SUDO ninja -C "$b" install; $SUDO ldconfig; }

# ── raise wayland-protocols first (gtk4-layer-shell needs >=1.24) ────
if ! ge "$(ver wayland-protocols)" "$MIN_WPT"; then
  say "wayland-protocols: building (have $(ver wayland-protocols), need $MIN_WPT)"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/wayland/wayland-protocols "$w/s"
  meson_setup "$w/s" "$w/b" -Dtests=false; meson_finish "$w/b"; fi

# ── base libs always needed to build swayfx ────────────────────────────
if have_pc libdisplay-info; then say "libdisplay-info: present"; else
  say "libdisplay-info: building"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/emersion/libdisplay-info "$w/s"
  meson_setup "$w/s" "$w/b"; meson_finish "$w/b"; fi

if have_pc gtk4-layer-shell || have_pc gtk4-layer-shell-0; then say "gtk4-layer-shell: present"; else
  say "gtk4-layer-shell: building"; w=$(mktemp -d)
  git clone --depth 1 https://github.com/wmww/gtk4-layer-shell "$w/s"
  meson_setup "$w/s" "$w/b" -Dvapi=false -Dintrospection=false -Dsmoke-tests=false
  meson_finish "$w/b"; fi

# ── raise the wayland stack only if below the pin's floor ──────────────

if ! ge "$(ver libinput)" "$MIN_LI"; then
  say "libinput: building (have $(ver libinput), need $MIN_LI)"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/libinput/libinput "$w/s"
  meson_setup "$w/s" "$w/b" -Dtests=false -Ddocumentation=false -Dlibwacom=false
  meson_finish "$w/b"; fi

if ! ge "$(ver wayland-server)" "$MIN_WS"; then
  say "wayland: building (have $(ver wayland-server), need $MIN_WS)"; w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/wayland/wayland "$w/s"
  meson_setup "$w/s" "$w/b" -Ddocumentation=false -Dtests=false; meson_finish "$w/b"; fi

# ── wlroots matching the pinned swayfx ─────────────────────────────────
case "$PIN" in 0.6.*) WV=0.20;; 0.5.3*) WV=0.19;; 0.5.*) WV=0.18;; *) WV=0.17;; esac
if pkg-config --exists "wlroots-$WV"; then
  say "wlroots-$WV: present"
else
  say "wlroots-$WV: building (for swayfx $PIN)"; w=$(mktemp -d)
  if ! git clone --depth 1 --branch "$WV" https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/s" 2>/dev/null; then
    git clone --depth 1 https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/s"
    git -C "$w/s" checkout "$WV" 2>/dev/null || true; fi
  # option names differ across wlroots releases: try richest, fall back
  if ! meson_setup "$w/s" "$w/b" -Dexamples=false -Dlibliftoff=disabled >/tmp/wlr.log 2>&1; then
    rm -rf "$w/b"
    if ! meson_setup "$w/s" "$w/b" -Dexamples=false >>/tmp/wlr.log 2>&1; then
      rm -rf "$w/b"; meson_setup "$w/s" "$w/b" || { cat /tmp/wlr.log; exit 1; }
    fi
  fi
  meson_finish "$w/b"
fi

[[ -n "${GITHUB_ENV:-}" ]] && echo "SWAYFX_REF=$PIN" >> "$GITHUB_ENV"
export SWAYFX_REF="$PIN"
say "shared libs ready (swayfx $PIN, wlroots $WV)"
