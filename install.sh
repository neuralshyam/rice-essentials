#!/usr/bin/env bash
# m3chrome installer — a complete, monochrome sway(fx) desktop.
# Gap tools resolve through: native package → our prebuilt (GitHub Releases,
# sha256-verified) → source build (deps pre-installed). Same on every distro.
#
#   ./install.sh                 # interactive: pick theme, optional apps
#   ./install.sh --theme accent-violet --gui
#   ./install.sh --no-gui        # core desktop, no GUI companion apps
#   ./install.sh --list-themes
set -uo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
THEME=""
GUI_MODE="ask"      # ask | yes | no
SWAYFX=0
BUNDLED=0

# vendored-tools layer: prebuilts-first (GitHub Releases, sha256) → last-resort
# source build (deps must be pre-installed). Guarantees every gap tool resolves.
FAILED=()
# shellcheck source=vendor/common.sh
. "$REPO_DIR/vendor/common.sh"
m3_target

B=""; D=""; G=""; Y=""; R=""; N=""
if [[ -t 1 ]]; then B=$'\033[1m'; D=$'\033[2m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; N=$'\033[0m'; fi
info(){ printf '  %s✓%s %s\n' "$G" "$N" "$*"; }
warn(){ printf '  %s!%s %s\n' "$Y" "$N" "$*"; }
err(){  printf '  %s✗%s %s\n' "$R" "$N" "$*"; }
head1(){ printf '\n%s%s%s\n' "$B" "$*" "$N"; }
die(){ err "$*"; exit 1; }
have(){ command -v "$1" >/dev/null 2>&1; }

usage(){
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --theme) THEME="${2:?--theme needs a value}"; shift 2;;
    --gui) GUI_MODE="yes"; shift;;
    --no-gui) GUI_MODE="no"; shift;;
    --list-themes) bash "$REPO_DIR/render.sh" --list; exit 0;;
    -h|--help) usage; exit 0;;
    *) die "unknown argument: $1 (try --help)";;
  esac
done

[[ $EUID -eq 0 ]] && die "run as your normal user, not root (the script uses sudo as needed)."

# ── distro ────────────────────────────────────────────────────────────
detect_distro(){
  [[ -r /etc/os-release ]] || die "missing /etc/os-release"
  # shellcheck disable=SC1091
  . /etc/os-release
  local key="${ID:-} ${ID_LIKE:-}"
  case "$key" in
    *arch*|*manjaro*|*endeavouros*|*artix*) FAMILY=arch;;
    *fedora*|*rhel*|*centos*)               FAMILY=fedora;;
    *debian*|*ubuntu*|*linuxmint*|*pop*)    FAMILY=debian;;
    *) FAMILY=unknown;;
  esac
  case "$FAMILY" in
    arch)   PM=pacman;;
    fedora) PM=dnf;;
    debian) PM=apt;;
    *) die "unsupported distro (${PRETTY_NAME:-unknown}). Supported: Arch, Fedora, Debian/Ubuntu.";;
  esac
  info "detected: ${PRETTY_NAME:-$FAMILY} (family=$FAMILY, pm=$PM)"
}

pm_install(){ # <pkg...>  — tolerant caller decides what to do on failure
  case "$PM" in
    pacman) sudo pacman -S --needed --noconfirm "$@";;
    dnf)    sudo dnf install -y "$@";;
    apt)    sudo apt-get install -y "$@";;
  esac
}

install_list(){ # <label> <pkg...>  — installs each, never aborts on a single miss
  local label="$1"; shift
  local ok=0 miss=0 p
  for p in "$@"; do
    if pm_install "$p" >/tmp/m3chrome-pm.log 2>&1; then ok=$((ok+1)); else miss=$((miss+1)); warn "skip $p"; fi
  done
  info "$label: $ok installed, $miss skipped"
}

# ── theme select ──────────────────────────────────────────────────────
select_theme(){
  if [[ -z "$THEME" ]]; then
    head1 "Choose a theme"
    bash "$REPO_DIR/render.sh" --list
    printf '\n'
    read -rp "  theme id [neutral-dark]: " THEME || true
    THEME="${THEME:-neutral-dark}"
  fi
  bash "$REPO_DIR/render.sh" --list | awk '{print $1}' | grep -qx "$THEME" \
    || die "unknown theme '$THEME' (run ./install.sh --list-themes)"
  info "theme: $THEME"
}

# ── swayfx (compositor with blur) ─────────────────────────────────────
install_bundle(){ # one distro-agnostic tarball: compositor + all gap tools
  head1 "Vendored bundle (one distro-agnostic tarball)"
  if m3_install_bundle; then
    BUNDLED=1; SWAYFX=1
    info "bundle installed (m3-tools-$(m3_bundle_arch)) — swayfx + cliphist/swayosd/wlogout/tuigreet/bibata"
  else
    warn "bundle not available (no release asset / offline) — falling back to per-tool resolution"
  fi
}

install_swayfx(){
  head1 "Compositor (swayfx)"
  if [[ ${BUNDLED:-0} -eq 1 ]]; then SWAYFX=1; info "swayfx (bundled)"; return; fi
  case "$FAMILY" in
    arch)
      if have paru; then paru -S --needed --noconfirm swayfx bibata-cursor-theme && SWAYFX=1
      elif have yay; then yay -S --needed --noconfirm swayfx bibata-cursor-theme && SWAYFX=1
      else warn "no AUR helper (paru/yay). Install one, then: paru -S swayfx"; fi
      ;;
    fedora)
      sudo dnf copr enable -y swayfx/swayfx >/dev/null 2>&1 && sudo dnf install -y swayfx >/dev/null 2>&1 && SWAYFX=1 \
        || warn "swayfx COPR failed — falling back to stock sway"
      ;;
    debian)
      install_swayfx_vendored \
        || warn "swayfx unavailable for $M3_FAMILY/$M3_TOKEN/$M3_ARCH — using stock sway (no blur)"
      ;;
  esac
  if [[ $SWAYFX -eq 1 ]]; then info "swayfx installed — blur/rounding/shadows enabled"; else install_list "sway (fallback)" sway; fi
}

install_swayfx_vendored(){ # prebuilt for this distro/token/arch, else source build
  local src asset
  src=$(mktemp -d)
  if m3_fetch_prebuilt swayfx "$src" && { m3_place_libs "$src/lib"; m3_place_bins "$src"; }; then
    SWAYFX=1; m3_record swayfx prebuilt; rm -rf "$src"
    info "swayfx (prebuilt $M3_FAMILY/$M3_TOKEN/$M3_ARCH)"; return 0
  fi
  rm -rf "$src"
  warn "no prebuilt swayfx — building from source (needs meson/ninja/wlroots pre-installed)"
  if bash "$REPO_DIR/vendor/build.sh" swayfx >/tmp/m3chrome-build.log 2>&1; then
    asset=$(m3_asset swayfx); src=$(mktemp -d)
    if tar -C "$src" -xzf "$REPO_DIR/vendor/dist/$asset" && { m3_place_libs "$src/lib"; m3_place_bins "$src"; }; then
      SWAYFX=1; m3_record swayfx vendored; rm -rf "$src"
      info "swayfx (built from source)"; return 0
    fi
    rm -rf "$src"
  fi
  warn "swayfx build failed (see /tmp/m3chrome-build.log)"
  return 1
}

# ── vendored tools: native → prebuilt → source (never gives up silently) ──
tool_present(){
  case "$1" in
    data) [[ -d "/usr/share/icons/$2" || -d "$HOME/.local/share/icons/$2" ]];;
    compositor) true;;
    *) command -v "$2" >/dev/null 2>&1;;
  esac
}

ensure_tool(){
  local tool="$1" row bin kind native upstream bkind src asset ok=0
  row=$(m3_tool_row "$tool") || { err "$tool: not in vendor/tools.conf"; FAILED+=("$tool"); return 1; }
  IFS='|' read -r tool bin kind native upstream bkind <<<"$row"

  if tool_present "$kind" "$bin"; then info "$tool (present)"; m3_record "$tool" native; return 0; fi

  if pm_install "$native" >/tmp/m3chrome-pm.log 2>&1 && tool_present "$kind" "$bin"; then
    info "$tool (native)"; m3_record "$tool" native; return 0
  fi

  src=$(mktemp -d)
  if m3_fetch_prebuilt "$tool" "$src"; then
    if [[ "$kind" == data ]]; then m3_place_data "$src" && ok=1; else m3_place_libs "$src/lib"; m3_place_bins "$src" && ok=1; fi
  fi
  rm -rf "$src"
  if [[ $ok -eq 1 ]]; then
    info "$tool (prebuilt $M3_FAMILY/$M3_TOKEN/$M3_ARCH)"; m3_record "$tool" prebuilt; return 0
  fi

  warn "$tool: no prebuilt — building from source (build deps must be pre-installed)"
  if bash "$REPO_DIR/vendor/build.sh" "$tool" >/tmp/m3chrome-build.log 2>&1; then
    asset=$(m3_asset "$tool"); src=$(mktemp -d)
    if tar -C "$src" -xzf "$REPO_DIR/vendor/dist/$asset"; then
      if [[ "$kind" == data ]]; then m3_place_data "$src" && ok=1; else m3_place_libs "$src/lib"; m3_place_bins "$src" && ok=1; fi
    fi
    rm -rf "$src"
    if [[ $ok -eq 1 ]]; then
      info "$tool (built from source)"; m3_record "$tool" vendored; return 0
    fi
  fi

  err "$tool: UNRESOLVED (no native pkg, no prebuilt, source build failed — /tmp/m3chrome-build.log)"
  FAILED+=("$tool"); return 1
}

resolve_gaps(){
  head1 "Resolving vendored tools (native → prebuilt → source)"
  local t
  for t in cliphist swayosd wlogout tuigreet bibata; do ensure_tool "$t" || true; done
}

# ── base packages ─────────────────────────────────────────────────────
install_base(){
  head1 "Core desktop packages"
  [[ "$PM" == apt ]] && { info "apt-get update"; sudo apt-get update -y >/dev/null 2>&1 || warn "apt update failed"; }
  case "$FAMILY" in
    arch)
      install_list "core" waybar kitty fuzzel mako swaybg swayidle swaylock grim slurp wl-clipboard cliphist swayosd wlogout \
        playerctl brightnessctl pipewire wireplumber pipewire-pulse xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
        networkmanager bluez bluez-utils polkit-gnome greetd greetd-tuigreet unzip curl
      install_list "theme assets" ttf-jetbrains-mono-nerd ttf-inter adw-gtk3 papirus-icon-theme
      install_list "GUI apps" thunar pavucontrol blueman network-manager-applet imv
      ;;
    fedora)
      install_list "core" waybar kitty fuzzel mako swaybg swayidle swaylock grim slurp wl-clipboard cliphist swayosd wlogout \
        playerctl brightnessctl pipewire wireplumber xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
        NetworkManager bluez polkit-gnome greetd tuigreet unzip curl
      install_list "theme assets" jetbrains-mono-fonts-all rsms-inter-fonts papirus-icon-theme
      install_list "GUI apps" thunar pavucontrol blueman network-manager-applet imv
      ;;
    debian)
      install_list "core" sway waybar kitty fuzzel mako-notifier swaybg swayidle swaylock grim slurp wl-clipboard cliphist swayosd wlogout \
        playerctl brightnessctl pipewire wireplumber xdg-desktop-portal-wlr xdg-desktop-portal-gtk \
        network-manager bluez policykit-1-gnome greetd tuigreet unzip curl
      install_list "theme assets" fonts-jetbrains-mono fonts-inter papirus-icon-theme
      install_list "GUI apps" thunar pavucontrol blueman network-manager-gnome imv
      ;;
  esac
}

install_fonts(){
  head1 "Fonts"
  if fc-list 2>/dev/null | grep -qi 'JetBrainsMono Nerd'; then
    info "JetBrainsMono Nerd Font already present"
    return
  fi
  info "fetching JetBrainsMono Nerd Font (icons/glyphs)"
  local tmp; tmp=$(mktemp -d)
  if curl -fsSL -o "$tmp/jb.zip" https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip; then
    mkdir -p "$HOME/.local/share/fonts/JetBrainsMonoNF"
    if unzip -oq "$tmp/jb.zip" -d "$HOME/.local/share/fonts/JetBrainsMonoNF"; then
      fc-cache -f >/dev/null 2>&1 && info "Nerd font installed"
    else warn "unzip failed"; fi
  else
    warn "download failed — install ttf-jetbrains-mono-nerd manually"
  fi
  rm -rf "$tmp"
}

# ── optional GUI apps ─────────────────────────────────────────────────
maybe_gui(){
  head1 "Optional GUI companion apps"
  # declare: "label|command|archpkg|fedpkg|deb pkg"
  local apps=(
    "File manager|thunar|thunar|thunar|thunar"
    "Audio mixer|pavucontrol|pavucontrol|pavucontrol|pavucontrol"
    "Bluetooth manager|blueman-manager|blueman|blueman|blueman"
    "Network editor|nm-connection-editor|network-manager-applet|network-manager-applet|network-manager-gnome"
    "Image viewer|imv|imv|imv|imv"
  )
  local missing=()
  local a label cmd pkgs
  for a in "${apps[@]}"; do
    IFS='|' read -r label cmd _ _ _ <<<"$a"
    have "$cmd" || missing+=("$a")
  done
  if [[ ${#missing[@]} -eq 0 ]]; then info "all companion apps already present"; return; fi

  for a in "${missing[@]}"; do
    IFS='|' read -r label cmd _ _ _ <<<"$a"
    warn "missing: $label ($cmd)"
  done

  local do_it=0
  case "$GUI_MODE" in
    yes) do_it=1;;
    no)  info "skipping (--no-gui)";;
    ask) read -rp "  install missing companion apps? [Y/n] " ans || true
         case "${ans:-Y}" in [Yy]*) do_it=1;; *) :;; esac;;
  esac
  [[ $do_it -eq 1 ]] || { info "skipped companion apps"; return; }

  local pkg archpkg fedpkg debpkg
  for a in "${missing[@]}"; do
    IFS='|' read -r label cmd archpkg fedpkg debpkg <<<"$a"
    case "$FAMILY" in arch) pkg="$archpkg";; fedora) pkg="$fedpkg";; debian) pkg="$debpkg";; esac
    pm_install "$pkg" >/tmp/m3chrome-pm.log 2>&1 && info "$label installed" || warn "$label failed ($pkg)"
  done
}

# ── render + deploy ───────────────────────────────────────────────────
strip_fx(){ # remove swayfx-only directives for stock sway
  awk '
    /^[[:space:]]*layer_effects/ { inblock=1 }
    inblock { if (/\}/) inblock=0; next }
    /^[[:space:]]*(blur|blur_[a-z]+|corner_radius|shadows|shadows_on_csd|shadow_[a-z_]+|default_dim_inactive|animation_duration_ms)([[:space:]]|$)/ { next }
    { print }
  ' "$1"
}

backup_dir(){ # <path>
  [[ -e "$1" ]] || return 0
  local bak="$1.bak.$(date +%s)"
  mv "$1" "$bak" && warn "backed up $(basename "$1") -> $(basename "$bak")"
}

deploy(){
  head1 "Rendering + deploying ($THEME)"
  local stage; stage=$(mktemp -d)
  bash "$REPO_DIR/render.sh" "$THEME" "$REPO_DIR/templates" "$stage" >/dev/null || die "render failed"
  if [[ $SWAYFX -ne 1 ]]; then
    strip_fx "$stage/sway/config" >"$stage/sway/config.clean" && mv "$stage/sway/config.clean" "$stage/sway/config"
    warn "stock sway: stripped swayfx directives (no blur/rounding)"
  fi

  mkdir -p "$HOME/.config/m3chrome"
  cp "$REPO_DIR/wallpaper/"*.png "$HOME/.config/m3chrome/" && info "wallpapers -> ~/.config/m3chrome/"

  local d
  for d in sway waybar kitty fuzzel mako swayosd swaylock gtk-3.0 gtk-4.0 qt6ct wlogout; do
    [[ -d "$stage/$d" ]] || continue
    backup_dir "$HOME/.config/$d"
    mkdir -p "$HOME/.config/$d"
    cp -a "$stage/$d/." "$HOME/.config/$d/"
    info "~/.config/$d"
  done

  if have greetd; then
    sudo mkdir -p /etc/greetd
    sudo cp "$stage/greetd/config.toml" /etc/greetd/config.toml
    info "/etc/greetd/config.toml"
  else
    warn "greetd not installed — login manager not configured"
  fi
  rm -rf "$stage"
}

# ── services ──────────────────────────────────────────────────────────
services(){
  head1 "Enabling services"
  have systemctl || { warn "no systemctl (non-systemd?) — skipping"; return; }
  sudo systemctl enable --now NetworkManager >/dev/null 2>&1 && info "NetworkManager" || warn "NetworkManager"
  sudo systemctl enable --now bluetooth      >/dev/null 2>&1 && info "bluetooth"      || warn "bluetooth"
  if have greetd; then
    sudo systemctl enable greetd >/dev/null 2>&1 && info "greetd (login at next boot)" || warn "greetd"
    warn "if you have another display manager, disable it to avoid a conflict"
  fi
  sudo systemctl set-default graphical.target >/dev/null 2>&1 || true
}

# ── main ──────────────────────────────────────────────────────────────
printf '%s\n' "${B}m3chrome — monochrome sway(fx) desktop${N}  ${D}(inspiration: monochrome ricing, our own stack)${N}"
detect_distro
select_theme
install_base
install_bundle
install_swayfx
install_fonts
resolve_gaps
maybe_gui
deploy
services

head1 "Done"
comp="sway (no blur)"; [[ $SWAYFX -eq 1 ]] && comp="swayfx (blur)"
printf '  Reboot, log in via greetd (tuigreet), and sway starts.\n'
printf '  %sTheme:%s %s   %sCompositor:%s %s\n' "$B" "$N" "$THEME" "$B" "$N" "$comp"
printf '  Change theme later by rerunning: %s./install.sh --theme <id>%s\n' "$D" "$N"
printf '  Update vendored tools with: %sm3chrome update%s\n' "$D" "$N"

if [[ ${#FAILED[@]} -gt 0 ]]; then
  head1 "Unresolved tools"
  printf '  %sCould not be solved on this system:%s %s\n' "$R" "$N" "${FAILED[*]}"
  printf '  No native package, no prebuilt asset for %s/%s/%s, and source build\n' "$M3_FAMILY" "$M3_TOKEN" "$M3_ARCH"
  printf '  needs pre-installed build deps. Check /tmp/m3chrome-build.log, install deps, re-run.\n'
  exit 1
fi
printf '  %sAll vendored tools resolved.%s\n' "$G" "$N"
