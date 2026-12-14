#!/usr/bin/env bash
# vendor/ci/build-libs.sh — ensure shared libs some distros lack are available
# in /usr/local before tools compile. build.sh bundles whatever the tools link
# from /usr/local/lib into the release archive (self-contained prebuilts).
set -euo pipefail

SUDO=""; [[ $EUID -ne 0 ]] && SUDO=sudo
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:${PKG_CONFIG_PATH:-}"
say(){ printf '  · %s\n' "$*"; }
have_pc(){ pkg-config --exists "$1" 2>/dev/null; }

meson_build(){ # <srcdir> <builddir> <extra meson args...>
  local src="$1" b="$2"; shift 2
  meson setup "$b" "$src" --prefix=/usr/local --buildtype=release "$@"
  ninja -C "$b"
  $SUDO ninja -C "$b" install
  $SUDO ldconfig
}

# ── libdisplay-info (wlroots >=0.17 dependency) — absent on old distros ─
if have_pc libdisplay-info; then
  say "libdisplay-info: present"
else
  say "libdisplay-info: building from source"
  w=$(mktemp -d)
  git clone --depth 1 https://gitlab.freedesktop.org/emersion/libdisplay-info "$w/src"
  meson_build "$w/src" "$w/b"
fi

# ── gtk4-layer-shell (swayosd) — absent from Debian/Ubuntu stable ──────
if have_pc gtk4-layer-shell || have_pc gtk4-layer-shell-0; then
  say "gtk4-layer-shell: present"
else
  say "gtk4-layer-shell: building from source"
  w=$(mktemp -d)
  git clone --depth 1 https://github.com/wmww/gtk4-layer-shell "$w/src"
  meson_build "$w/src" "$w/b" -Dvapi=false -Dintrospection=false -Dsmoke-tests=false
fi

# ── wlroots (swayfx) — must match swayfx's required version ────────────
if pkg-config --list-all 2>/dev/null | grep -qE '^wlroots(-[0-9.]+)?[[:space:]]'; then
  say "wlroots: present"
else
  say "wlroots: building from source"
  w=$(mktemp -d)
  git clone --depth 1 https://github.com/WillPower3309/swayfx "$w/swayfx"
  ref=$(grep -oE "wlroots-[0-9]+\.[0-9]+" "$w/swayfx/meson.build" 2>/dev/null | head -1 | sed "s/wlroots-//")
  ref=${ref:-0.20}
  say "wlroots: swayfx wants ~$ref"
  if ! git clone --depth 1 --branch "$ref" https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/wlroots" 2>/dev/null; then
    git clone --depth 1 https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/wlroots"
    git -C "$w/wlroots" checkout "$ref" 2>/dev/null || true
  fi
  meson_build "$w/wlroots" "$w/wb" -Dexamples=false -Dlibliftoff=disabled
fi

say "shared libs ready"
