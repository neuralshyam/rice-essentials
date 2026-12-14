#!/usr/bin/env bash
# m3chrome renderer — stamps a chosen theme's palette into *.tmpl configs.
#
#   ./render.sh --list                 # print available theme ids
#   ./render.sh <theme> <src> <out>    # render every *.tmpl under src into out
#
# Templates reference colours as @C_BG@, @C_ACCENT@, @C_SURFACE_A90@, @C_BG_RAW@, etc.
# _RAW  -> value without leading '#'   (for tools like fuzzel that want bare hex)
# _A90 / _A80 / _A60 / _A30 -> 8-digit hex with alpha (E6/CC/99/4D) for CSS/kitty.
set -euo pipefail

self_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
themes_file="$self_dir/themes/themes.conf"
FONT_MONO="${FONT_MONO:-JetBrainsMono Nerd Font}"
FONT_UI="${FONT_UI:-Inter}"

if [[ "${1:-}" == "--list" || "${1:-}" == "-l" ]]; then
  awk -F'|' '!/^#/ && NF>2 { gsub(/^[ \t]+|[ \t]+$/, "", $1); gsub(/^[ \t]+|[ \t]+$/, "", $2); printf "%-15s %s\n", $1, $2 }' "$themes_file"
  exit 0
fi

theme="${1:?usage: render.sh <theme> <src_dir> <out_dir>  |  render.sh --list}"
src="${2:?missing src_dir}"
out="${3:?missing out_dir}"

row=$(awk -F'|' -v want="$theme" 'BEGIN{OFS="|"}
  /^#/ || NF<3 { next }
  { for (i=1;i<=NF;i++){ gsub(/^[ \t]+|[ \t]+$/, "", $i) }; if ($1==want) { print; exit } }
' "$themes_file")
[[ -n "$row" ]] || { echo "render.sh: unknown theme '$theme' (try --list)" >&2; exit 1; }

IFS='|' read -r _id _desc C_BG C_SURFACE C_SURFACE2 C_OUTLINE C_MUTED C_SUBTLE C_FG C_FG_BRIGHT C_ACCENT C_ACCENT_FG C_URGENT <<<"$row"

# light vs dark auto-detect from background luminance (for GTK/icon theme pick)
_bg=${C_BG#\#}
_r=$((16#${_bg:0:2})); _g=$((16#${_bg:2:2})); _b=$((16#${_bg:4:2}))
_lum=$(( (_r*299 + _g*587 + _b*114) / 1000 ))
if (( _lum > 140 )); then
  GTK_THEME="adw-gtk3"; ICON_THEME="Papirus"; PREFER_DARK="false"
else
  GTK_THEME="adw-gtk3-dark"; ICON_THEME="Papirus-Dark"; PREFER_DARK="true"
fi
CURSOR_THEME="Bibata-Modern-Classic"
if [[ $PREFER_DARK == "true" ]]; then WALLPAPER="wallpaper-dark.png"; else WALLPAPER="wallpaper-light.png"; fi

TOKENS=(C_BG C_SURFACE C_SURFACE2 C_OUTLINE C_MUTED C_SUBTLE C_FG C_FG_BRIGHT C_ACCENT C_ACCENT_FG C_URGENT)
ALPHAS=(A90:E6 A80:CC A60:99 A30:4D)

esc() { local s=$1; s=${s//\\/\\\\}; s=${s//&/\\&}; printf '%s' "$s"; }

sed_file=$(mktemp)
trap 'rm -f "$sed_file"' EXIT

for t in "${TOKENS[@]}"; do
  val="${!t-}"
  printf 's|@%s@|%s|g\n' "$t" "$(esc "$val")" >>"$sed_file"
  if [[ $val == \#* ]]; then
    raw=${val#\#}
    printf 's|@%s_RAW@|%s|g\n' "$t" "$(esc "$raw")" >>"$sed_file"
    printf 's|@%s_ARGB@|%s|g\n' "$t" "$(esc "#ff${raw}")" >>"$sed_file"
    for ap in "${ALPHAS[@]}"; do
      printf 's|@%s_%s@|%s%s|g\n' "$t" "${ap%%:*}" "$(esc "$val")" "${ap#*:}" >>"$sed_file"
    done
  fi
done
for t in FONT_MONO FONT_UI GTK_THEME ICON_THEME CURSOR_THEME PREFER_DARK WALLPAPER; do
  printf 's|@%s@|%s|g\n' "$t" "$(esc "${!t}")" >>"$sed_file"
done

count=0
while IFS= read -r -d '' tmpl; do
  rel=${tmpl#"$src"/}
  dest="$out/${rel%.tmpl}"
  mkdir -p "$(dirname "$dest")"
  sed -f "$sed_file" "$tmpl" >"$dest"
  count=$((count + 1))
done < <(find "$src" -type f -name '*.tmpl' -print0)

echo "rendered $count template(s) for theme '$theme' -> $out"
