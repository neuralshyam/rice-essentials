#!/usr/bin/env bash
# vendor/ci/build-libs.sh — ensure shared libs that some distros lack are
# available (built into /usr/local) before tools compile. build.sh then bundles
# whatever the tools link from /usr/local/lib into the release archive.
set -euo pipefail

SUDO=""; [[ $EUID -ne 0 ]] && SUDO=sudo
say(){ printf '  · %s\n' "$*"; }
have_pc(){ pkg-config --exists "$1" 2>/dev/null; }

# ── gtk4-layer-shell (swayosd) — absent from Debian/Ubuntu stable ──────
if have_pc gtk4-layer-shell || have_pc gtk4-layer-shell-0; then
  say "gtk4-layer-shell: present"
else
  say "gtk4-layer-shell: building from source"
  w=$(mktemp -d)
  git clone --depth 1 https://github.com/wmww/gtk4-layer-shell "$w/src"
  meson setup "$w/b" "$w/src" --prefix=/usr/local --buildtype=release >/dev/null
  ninja -C "$w/b" >/dev/null
  $SUDO ninja -C "$w/b" install >/dev/null
  $SUDO ldconfig
  say "gtk4-layer-shell: installed to /usr/local"
fi

# ── wlroots (swayfx) — version must match what swayfx's meson requires ─
if have_pc wlroots || have_pc wlroots-0.18 || have_pc wlroots-0.19; then
  say "wlroots: present"
else
  say "wlroots: building from source"
  w=$(mktemp -d)
  git clone --depth 1 https://github.com/WillPower3309/swayfx "$w/swayfx"
  ref=$(grep -oE "wlroots(-[0-9.]+)?[^)]*" "$w/swayfx/meson.build" 2>/dev/null \
        | grep -oE "[0-9]+\.[0-9]+" | sort -V | tail -1)
  ref=${ref:-0.18}
  say "wlroots: swayfx wants ~$ref"
  if ! git clone --depth 1 --branch "$ref" https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/wlroots" 2>/dev/null; then
    git clone --depth 1 https://gitlab.freedesktop.org/wlroots/wlroots.git "$w/wlroots"
    git -C "$w/wlroots" checkout "$ref" 2>/dev/null || true
  fi
  meson setup "$w/wb" "$w/wlroots" --prefix=/usr/local --buildtype=release \
    -Dexamples=false -Dtests=false >/dev/null
  ninja -C "$w/wb" >/dev/null
  $SUDO ninja -C "$w/wb" install >/dev/null
  $SUDO ldconfig
  say "wlroots: installed to /usr/local"
fi

say "shared libs ready"
