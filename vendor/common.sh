#!/usr/bin/env bash
# vendor/common.sh — shared logic for m3chrome vendored tools.
# Sourced by install.sh and the `m3chrome` CLI. Single source of truth for
# target detection, asset naming, release URLs, checksum verify, state.
#
# Not safe under `set -e`: callers decide. Functions return non-zero on miss.

M3_HAVE_STATE=0

_m3_init(){
  [[ $M3_HAVE_STATE -eq 1 ]] && return 0
  M3_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
  M3_RELEASE_CONF="$M3_ROOT/vendor/release.conf"
  M3_TOOLS_CONF="$M3_ROOT/vendor/tools.conf"
  M3_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/m3chrome"
  REPO=""; VERSION=""; ASSET_BASE=""
  if [[ -r "$M3_RELEASE_CONF" ]]; then
    local k v line
    while IFS= read -r line; do
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      [[ "$line" == *=* ]] || continue
      k="${line%%=*}"; v="${line#*=}"
      v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
      k="${k//[[:space:]]/}"
      case "$k" in
        REPO) REPO="$v";;
        VERSION) VERSION="$v";;
        ASSET_BASE) ASSET_BASE="$v";;
      esac
    done < "$M3_RELEASE_CONF"
  fi
  M3_HAVE_STATE=1
}

# distro family + version token + arch (matches our prebuilt matrix)
m3_target(){
  _m3_init
  local id="" like="" vid="" codename=""
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    ( . /etc/os-release; printf '%s\n%s\n%s\n%s\n' "${ID:-}" "${ID_LIKE:-}" "${VERSION_ID:-}" "${VERSION_CODENAME:-}" ) > /tmp/.m3os.$$ 2>/dev/null
    { read -r id; read -r like; read -r vid; read -r codename; } < /tmp/.m3os.$$ 2>/dev/null
    rm -f /tmp/.m3os.$$
  fi
  case " $id $like " in
    *arch*|*manjaro*|*endeavouros*|*artix*) M3_FAMILY=arch;   M3_TOKEN=rolling;;
    *fedora*|*rhel*|*centos*)               M3_FAMILY=fedora; M3_TOKEN="${vid:-latest}";;
    *ubuntu*|*linuxmint*|*pop*)             M3_FAMILY=ubuntu; M3_TOKEN="${codename:-latest}";;
    *debian*)                               M3_FAMILY=debian; M3_TOKEN="${codename:-stable}";;
    *)                                      M3_FAMILY=unknown; M3_TOKEN=unknown;;
  esac
  case "$(uname -m)" in
    x86_64|amd64) M3_ARCH=x86_64;;
    aarch64|arm64) M3_ARCH=aarch64;;
    *) M3_ARCH="$(uname -m)";;
  esac
}

m3_asset(){ printf '%s-%s-%s-%s.tar.gz\n' "$1" "$M3_FAMILY" "$M3_TOKEN" "$M3_ARCH"; }

m3_base(){ # download base for the pinned VERSION (or override)
  _m3_init
  if [[ -n "$ASSET_BASE" ]]; then printf '%s\n' "$ASSET_BASE"; return; fi
  [[ -n "$REPO" ]] || return 1
  printf 'https://github.com/%s/releases/download/%s\n' "$REPO" "$VERSION"
}

m3_latest_version(){ # resolve newest release tag (for `m3chrome update`)
  _m3_init
  [[ -n "$REPO" ]] || return 1
  curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null \
    | grep -m1 '"tag_name"' | sed -E 's/.*"tag_name":[[:space:]]*"([^"]+)".*/\1/'
}

# tool row from tools.conf: tool|bin|kind|native|upstream|build_kind
m3_tool_row(){
  _m3_init
  awk -F'|' -v t="$1" '$1==t && $1 !~ /^[[:space:]]*#/ {print; f=1} END{exit !f}' "$M3_TOOLS_CONF"
}

# verify sha256 of $1 against asset name $2 in sums file $3
m3_verify(){
  local want
  want=$(awk -v a="$2" '$2==a{print $1; exit}' "$3")
  [[ -n "$want" ]] || return 1
  printf '%s  %s\n' "$want" "$1" | sha256sum -c --quiet - 2>/dev/null
}

# download + verify + extract one tool's prebuilt into $2. Return !0 on any miss.
m3_fetch_prebuilt(){
  m3_target
  local tool="$1" dest="$2" asset base url tmp
  asset=$(m3_asset "$tool")
  base=$(m3_base) || return 1
  url="$base/$asset"
  tmp=$(mktemp -d) || return 1
  if ! curl -fsSL -o "$tmp/$asset" "$url" 2>/dev/null; then rm -rf "$tmp"; return 1; fi
  if ! curl -fsSL -o "$tmp/sums" "$base/sha256sums.txt" 2>/dev/null; then rm -rf "$tmp"; return 1; fi
  if ! m3_verify "$tmp/$asset" "$asset" "$tmp/sums"; then
    rm -rf "$tmp"; return 1
  fi
  mkdir -p "$dest"
  if ! tar -C "$dest" -xzf "$tmp/$asset"; then rm -rf "$tmp"; return 1; fi
  rm -rf "$tmp"
  return 0
}

# place executables from $2 into /usr/local/bin (system PATH for sway/greeter)
m3_place_bins(){
  local src="$1" f n=0
  while IFS= read -r f; do
    sudo install -Dm755 "$f" "/usr/local/bin/$(basename "$f")" && n=$((n+1))
  done < <(find "$src" -maxdepth 1 -type f -perm -u+x)
  [[ $n -gt 0 ]]
}

# place icon/cursor data dirs from $2 into /usr/share/icons
m3_place_data(){
  local src="$1" found=0 d
  for d in "$src"/*/; do
    [[ -d "$d" ]] || continue
    sudo mkdir -p /usr/share/icons
    sudo cp -a "$d" /usr/share/icons/ && found=1
  done
  [[ $found -eq 1 ]]
}

# place bundled shared libraries into /usr/local/lib and refresh the loader cache
m3_place_libs(){
  local src="$1" f n=0
  [[ -d "$src" ]] || return 0
  for f in "$src"/*; do
    [[ -f "$f" ]] || continue
    sudo install -Dm755 "$f" "/usr/local/lib/$(basename "$f")" && n=$((n+1))
  done
  [[ $n -gt 0 ]] && sudo ldconfig 2>/dev/null
  return 0
}

m3_record(){ # tool source(native|vendored|prebuilt)
  mkdir -p "$M3_STATE_DIR"
  printf '%s %s\n' "$1" "$2" >> "$M3_STATE_DIR/vendor.list"
}

m3_vendored_tools(){ # tools recorded as vendored/prebuilt
  [[ -r "$M3_STATE_DIR/vendor.list" ]] || return 0
  awk '$2=="vendored"||$2=="prebuilt"{print $1}' "$M3_STATE_DIR/vendor.list" | sort -u
}

m3_source_build(){ # build from source via vendor/build.sh (deps must be present)
  bash "$M3_ROOT/vendor/build.sh" "$1"
}

# ── distro-agnostic bundle: one tarball per arch (m3-tools-<arch>) ─────
m3_bundle_arch(){
  case "$(uname -m)" in
    x86_64|amd64) echo x86_64;;
    aarch64|arm64) echo aarch64;;
    *) echo "$(uname -m)";;
  esac
}

# Download + verify + install the whole rice toolset in one shot.
m3_install_bundle(){
  _m3_init
  local arch asset base tmp dest d t
  arch=$(m3_bundle_arch)
  asset="m3-tools-$arch.tar.gz"
  base=$(m3_base) || return 1
  tmp=$(mktemp -d) || return 1
  if ! curl -fsSL -o "$tmp/$asset" "$base/$asset" 2>/dev/null; then rm -rf "$tmp"; return 1; fi
  if ! curl -fsSL -o "$tmp/sums" "$base/sha256sums.txt" 2>/dev/null; then rm -rf "$tmp"; return 1; fi
  if ! m3_verify "$tmp/$asset" "$asset" "$tmp/sums"; then rm -rf "$tmp"; return 1; fi
  dest="$tmp/x"; mkdir -p "$dest"
  if ! tar -C "$dest" -xzf "$tmp/$asset"; then rm -rf "$tmp"; return 1; fi
  [[ -d "$dest/lib" ]] && m3_place_libs "$dest/lib"
  [[ -d "$dest/bin" ]] && m3_place_bins "$dest/bin"
  if [[ -d "$dest/share/icons" ]]; then
    for d in "$dest/share/icons"/*/; do
      [[ -d "$d" ]] || continue
      sudo mkdir -p /usr/share/icons && sudo cp -a "$d" /usr/share/icons/
    done
  fi
  for t in cliphist swayosd wlogout tuigreet bibata swayfx; do m3_record "$t" prebuilt; done
  sudo mkdir -p /usr/local/lib/m3chrome && printf '%s\n' "$arch" | sudo tee /usr/local/lib/m3chrome/bundle.arch >/dev/null
  rm -rf "$tmp"
  return 0
}
