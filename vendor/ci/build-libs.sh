#!/usr/bin/env bash
# vendor/ci/build-libs.sh — ONE baseline: Ubuntu 22.04 (glibc 2.35). Builds only
# the shared libs swayfx needs, into /usr/local. Version-pinned so upstream HEAD
# drift can't break the build. The bundle copies /usr/local libs in; the host
# supplies glibc + GPU stack. glibc 2.35 => Ubuntu 22.04+, Debian 12+, Fedora
# 36+, Arch — every currently-supported desktop.
set -euo pipefail

SUDO=""; [[ $EUID -ne 0 ]] && SUDO=sudo
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:${PKG_CONFIG_PATH:-}"

# Pinned compositor: swayfx 0.4 (wlroots 0.17) — newest whose runtime ABI fits
# this baseline's GPU stack while still running on every newer distro.
PIN="${M3_PIN_SWAYFX:-0.4}"
case "$PIN" in
  0.6.1) MIN_WPT=1.41; MIN_LI=1.26; MIN_WS=1.24;;
  0.5.3) MIN_WPT=1.31; MIN_LI=1.26; MIN_WS=1.23.1;;
  0.5.1) MIN_WPT=1.31; MIN_LI=1.26; MIN_WS=1.23;;
  *)     MIN_WPT=1.24; MIN_LI=1.21; MIN_WS=1.22;;
esac
# pinned library versions (contemporary with swayfx 0.4; safe on GTK 4.6)
V_WPT=1.34; V_LI=1.25.0; V_WS=1.22.0; V_LDI=0.1.1; V_GLS=1.0.0; V_DRM=2.4.120; V_PIX=0.42.2

say(){ printf '  · %s\n' "$*"; }
have_pc(){ pkg-config --exists "$1" 2>/dev/null; }
ver(){ pkg-config --modversion "$1" 2>/dev/null || echo 0; }
ge(){ [[ -n "${1:-}" ]] || return 1; [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | tail -1)" == "$1" ]]; }
pclone(){ local u=$1 r=$2 d=$3; git clone --depth 1 --branch "$r" "$u" "$d" 2>/dev/null || git clone --depth 1 "$u" "$d"; }
msetup(){ local src=$1 b=$2; shift 2; meson setup "$b" "$src" --prefix=/usr/local --libdir=/usr/local/lib --buildtype=release "$@"; }
mfinish(){ local b=$1; ninja -C "$b"; $SUDO ninja -C "$b" install; $SUDO ldconfig; }

# wayland-protocols first (gtk4-layer-shell needs >=1.24)
if ! ge "$(ver wayland-protocols)" "$V_WPT"; then
  say "wayland-protocols $V_WPT (have $(ver wayland-protocols); wlroots needs >=1.32)"; w=$(mktemp -d)
  pclone https://gitlab.freedesktop.org/wayland/wayland-protocols "$V_WPT" "$w/s"
  msetup "$w/s" "$w/b" -Dtests=false; mfinish "$w/b"; fi

if have_pc libdisplay-info; then say "libdisplay-info: present"; else
  say "libdisplay-info $V_LDI"; w=$(mktemp -d)
  pclone https://gitlab.freedesktop.org/emersion/libdisplay-info "$V_LDI" "$w/s"
  msetup "$w/s" "$w/b"; mfinish "$w/b"; fi

if have_pc gtk4-layer-shell || have_pc gtk4-layer-shell-0; then say "gtk4-layer-shell: present"; else
  say "gtk4-layer-shell $V_GLS"; w=$(mktemp -d)
  pclone https://github.com/wmww/gtk4-layer-shell "$V_GLS" "$w/s"
  msetup "$w/s" "$w/b" -Dvapi=false -Dintrospection=false -Dsmoke-tests=false; mfinish "$w/b"; fi

if ! ge "$(ver libdrm)" 2.4.114; then
  say "libdrm $V_DRM (have $(ver libdrm); wlroots needs >=2.4.114)"; w=$(mktemp -d)
  pclone https://gitlab.freedesktop.org/mesa/drm.git "libdrm-$V_DRM" "$w/s"
  msetup "$w/s" "$w/b" -Dtests=false; mfinish "$w/b"; fi

if ! ge "$(ver pixman-1)" 0.42.0; then
  say "pixman $V_PIX (have $(ver pixman-1); wlroots needs >=0.42)"; w=$(mktemp -d)
  pclone https://gitlab.freedesktop.org/pixman/pixman.git "pixman-$V_PIX" "$w/s"
  msetup "$w/s" "$w/b"; mfinish "$w/b"; fi

if ! ge "$(ver libinput)" "$MIN_LI"; then
  say "libinput $V_LI (have $(ver libinput))"; w=$(mktemp -d)
  pclone https://gitlab.freedesktop.org/libinput/libinput "$V_LI" "$w/s"
  msetup "$w/s" "$w/b" -Dtests=false -Ddocumentation=false -Dlibwacom=false; mfinish "$w/b"; fi

if ! ge "$(ver wayland-server)" "$MIN_WS"; then
  say "wayland $V_WS (have $(ver wayland-server))"; w=$(mktemp -d)
  pclone https://gitlab.freedesktop.org/wayland/wayland "$V_WS" "$w/s"
  msetup "$w/s" "$w/b" -Ddocumentation=false -Dtests=false; mfinish "$w/b"; fi

# wlroots matching the pinned swayfx
case "$PIN" in 0.6.*) WV=0.20;; 0.5.3*) WV=0.19;; 0.5.*) WV=0.18;; *) WV=0.17;; esac
if pkg-config --exists "wlroots-$WV"; then
  say "wlroots-$WV: present"
else
  say "wlroots-$WV (for swayfx $PIN)"; w=$(mktemp -d)
  pclone https://gitlab.freedesktop.org/wlroots/wlroots.git "$WV" "$w/s"
  if ! msetup "$w/s" "$w/b" -Dexamples=false -Dlibliftoff=disabled >/tmp/wlr.log 2>&1; then
    rm -rf "$w/b"
    if ! msetup "$w/s" "$w/b" -Dexamples=false >>/tmp/wlr.log 2>&1; then
      rm -rf "$w/b"; msetup "$w/s" "$w/b" || { cat /tmp/wlr.log; exit 1; }; fi
  fi
  mfinish "$w/b"
fi

# swayfx depends on unversioned 'wlroots'; wlroots installs wlroots-<maj>.<min>.pc
if [[ -f "/usr/local/lib/pkgconfig/wlroots-$WV.pc" ]]; then
  $SUDO ln -sf "wlroots-$WV.pc" /usr/local/lib/pkgconfig/wlroots.pc
  say "alias: wlroots.pc -> wlroots-$WV.pc"
fi

# scenefx (scene-graph + blur) matching wlroots: swayfx 0.4 -> scenefx 0.1
if have_pc scenefx; then say "scenefx: present"; else
  say "scenefx 0.1 (for swayfx $PIN / wlroots $WV)"; w=$(mktemp -d)
  pclone https://github.com/wlrfx/scenefx "0.1" "$w/s"
  export CFLAGS="-include GLES2/gl2ext.h ${CFLAGS:-}"
  msetup "$w/s" "$w/b"; mfinish "$w/b"; unset CFLAGS; fi

[[ -n "${GITHUB_ENV:-}" ]] && echo "SWAYFX_REF=$PIN" >> "$GITHUB_ENV"
export SWAYFX_REF="$PIN"
say "shared libs ready (swayfx $PIN, wlroots $WV)"
