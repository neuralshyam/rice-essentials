# m3chrome

A complete, monochrome screenshot-ready **sway(fx)** desktop — our own minimal stack, configs written from scratch. Inspired by monochrome ricing; not a port of anyone's dotfiles.

> Inspiration, not copying. No third-party config code is reused.

## Stack

| Role | Tool |
|---|---|
| Compositor | **swayfx** (blur, rounded corners, shadows) — falls back to stock sway |
| Login | greetd + tuigreet |
| Bar | waybar (workspaces, window, tray, volume, net, bluetooth, cpu/mem, battery, clock, power) |
| Launcher | fuzzel |
| Notifications | mako |
| OSD | swayosd |
| Power menu | wlogout |
| Clipboard | cliphist + wl-clipboard |
| Lock / idle | swaylock / swayidle |
| Wallpaper | swaybg (generated) |
| Terminal | kitty |
| Screenshots | grim + slurp |
| Theming | GTK (adw-gtk3 + override) · Qt (qt6ct/Fusion) · Papirus icons · Bibata cursor · JetBrainsMono Nerd + Inter |

## Theming model

One catalog, one renderer, no pywal, no runtime color loop.

- `themes/themes.conf` — **15 themes**: 10 neutral (pure/cool/warm × dark/light, high/low contrast, graphite, porcelain) + 5 single-accent (red/amber/violet/cyan/green on neutral-dark).
- `templates/**/*.tmpl` — real configs with `@TOKEN@` color slots.
- `render.sh <theme> <src> <out>` — stamps the chosen palette into every template.
- Light vs dark (GTK theme, icon theme, wallpaper variant) is **auto-detected from background luminance**.

```
./render.sh --list
./render.sh accent-violet templates /tmp/out
```

## Install

```
git clone <this-repo> && cd m3chrome
./install.sh                 # interactive: pick theme + optional GUI apps
./install.sh --theme graphite --gui
./install.sh --no-gui
```

The installer detects the distro, installs packages, fetches JetBrainsMono Nerd Font if missing, renders your theme, deploys to `~/.config` (backing up existing dirs), writes `/etc/greetd/config.toml`, and enables services.

## Vendored tools — every gap is solved

The rice-critical tools (`cliphist`, `swayosd`, `wlogout`, `tuigreet`, `swayfx`,
`bibata` cursor) are not consistently packaged across distros. We don't accept
"missing on Debian." Each one resolves through a guaranteed chain:

```
native package  →  our prebuilt (GitHub Releases, sha256-verified)  →  source build
```

- **Prebuilts-first.** Our CI builds every tool per distro/arch; most users never compile.
- **Matrix:** Arch · Fedora (current + N-1) · Debian (stable + oldstable) · Ubuntu LTS (+ previous) × **x86_64 + aarch64**.
- **Last resort** is a source build — build deps must be pre-installed (by design).
- If any tool still can't resolve, the installer **fails loudly** and names it. No silent gaps.

**One-time setup before publishing:** set `REPO` and `VERSION` in
`vendor/release.conf`. The installer/CI derive download URLs from it.

```
m3chrome update   # re-fetch latest vendored tools, sha256-verified
m3chrome status   # target, release, vendored tools
./vendor/build.sh all        # what CI runs (needs build deps)
./vendor/build.sh --check wlogout   # report missing build deps
```

## Support

All supported distros get the **full** rice (blur included) — because the gap
tools come from us, not the distro repos.

| Arch | Fedora | Debian / Ubuntu |
|---|---|---|
| Native / AUR where present; prebuilt otherwise | Repo + COPR where present; prebuilt otherwise | Prebuilt (swayfx + tools) or source build |

## Notes / roadmap

- Set `vendor/release.conf` + run the CI workflow to publish the matrix.
- First real boot-test on each target distro (not exercised in this environment).
- Verify CI image tags / dep packages on the first real run (workflow is default-tagged).

Inspired by the monochrome aesthetic of AdiKsOnDev/Monoland. All configs here are original.
