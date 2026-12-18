![kanshi_gui banner](https://raw.githubusercontent.com/nurkert/kanshi_gui/main/assets/banner.png)

**kanshi_gui** is a graphical user interface based on Flutter for managing dynamic monitor setups under Wayland. It simplifies the creation and switching between different display profiles and thus extends/simplifies the functionality of the [kanshi](https://sr.ht/~emersion/kanshi/) tool.

![kanshi_gui banner](https://raw.githubusercontent.com/nurkert/kanshi_gui/main/assets/example.png)

Currently, _kanshi_gui does not claim to map all functionalities of kanshi_ in a graphical environment. It was originally only intended to be a helpful tool for configuring new monitor setups quickly, easily and precisely.

> **Status: maintenance mode.** kanshi_gui keeps working and keeps getting fixes, but new work on arranging screens under sway now happens in **[Sway Things](https://sway-things.org)** ([source](https://github.com/mowi12/sway-things)), a settings app for sway and SwayFX that covers displays, display profiles with kanshi, workspace placement and mirroring among much else. If you run sway, have a look at it. Sway Things is for sway and SwayFX only: on Hyprland, niri, Wayfire and other wlroots compositors kanshi_gui remains the tool, and 2.5 is the release that brought it up to what was learned there.

## Features

- **Live apply** — drag, scale or rotate a monitor and the change goes into the running compositor immediately. No more "save & restart" for every tweak.
- **Safety net** — mode changes and output-disables come with a 15-second countdown banner; "Keep" cements them, otherwise the layout reverts itself.
- **Hard block** against locking yourself out: the last enabled output cannot be disabled.
- **Smart snapping** — Figma-style cyan guide lines, corner alignment (top / bottom / center) when an edge snaps, and a learning alignment magnet that backs off after you escape it twice in one drag.
- **Hotplug aware** — connect or disconnect a monitor and the app refreshes itself instantly.
- **Identify displays** — a light-bulb button flashes pulsing numbers on each tile so you know which one is which.
- **Workspace placement (opt-in)** — a picture of your screens with the number keys sitting on them, one tap from the main window. Drag a number onto another screen, or tap it to send it right; four shortcuts cover the common shapes (*left to right* → 1 4 7 · 2 5 8 · 3 6 9, *a block per screen* → 1 2 3 · 4 5 6 · 7 8 9, *where they are now*, *my own*). **Off by default** so a first launch never reshuffles anyone's workspaces.
- **It works with the app closed** — switch "Keep this up with the app closed" on in the Workspaces sheet and every profile in the kanshi config says in plain comment lines which workspaces go on which screen, followed by one line: `exec kanshi-gui-workspaced --from-kanshi`. kanshi runs it the moment it has switched the screens on. The helper tells sway where each workspace belongs — its own screen first, the others after it, so a workspace whose screen goes away moves to the next one and comes back when the screen returns — moves the open ones that stand elsewhere, hands every screen back the workspace it showed, and leaves the focus where it was. A reload after a save only re-declares; it never moves what is open. sway keeps the first screens it was told for a workspace until it reads its config again, so after a change of desk the helper reloads sway when an older declaration would still lead a workspace to the wrong screen (at most three times a minute; `"workspaceReloadsSway": false` in `~/.config/kanshi-gui/settings.json` switches that off). `kanshi-gui-workspaced --dry-run` prints what it would do without doing it, and `journalctl --user -t kanshi-gui-workspaced` shows what it did. The helper ships with every package, switched off.
- **A screen alone comes back on** — the config carries a fallback profile for every screen of your setups that has no single-screen setup of its own. A laptop panel that your docked setup switches off is switched on again when the dock goes, instead of leaving you without a screen. The fallbacks stand last in the file, so every setup you made wins over them. (Advanced → Unknown desks.)
- **A new screen asks once (Sway)** — plug a screen you have not set up into a desk you have, and one notification asks: *Mirror* or *Extend*. The answer is written into the kanshi config as a setup of its own, so the next time kanshi applies it without asking. No answer changes nothing, and if kanshi cannot apply the new setup the file goes back to what it was. Needs `notify-send` with action buttons, `wl-mirror` and `kanshictl`; the app's own window takes over while it is open. (Advanced → Unknown desks.)
- **Laptop lid (opt-in, Sway)** — Advanced → Lid. With the lid closed, the built-in screen is switched off while another screen is on, and its workspaces move over; it comes back when the lid opens. A lid closed with no other screen leaves it on, and a panel being mirrored onto a projector stays on. Switching it on shows and then adds two `bindswitch lid:…` lines to your sway config (switching it off takes them out again), and each kanshi profile carries `exec kanshi-gui-workspaced --lid`, so a screen plugged in with the lid already closed does not switch the panel back on. **Off by default.**
- **First-run wizard** — picks up your detected layout and proposes a sensible profile name.
- **Settings page** — a dedicated, grouped settings screen (behind the gear icon): theme (light/dark/system) and accent override, snap distance, scale-snapping, safety-net and revert timings, hotplug/suggestion notifications, wl-mirror scaling mode, backup retention, config-path override, and reset-to-defaults.
- **Profile management** — create, rename, delete; switch with one click.
- **Reload without a restart** — `kanshictl reload` when kanshi answers on its socket, a `SIGHUP` for a kanshi packaged without kanshictl, and a restart only when neither works, so re-applying a profile does not flicker the screens.
- **Compositor-agnostic** — auto-selects between `swaymsg` (Sway, full feature set) and `wlr-randr` (Hyprland / Wayfire / niri / other wlroots-style compositors) at startup; falls back to an offline editor when neither is installed.

> **Heads-up:** the rich features (mirror onto another output, identify-banners on each screen, opt-in workspace placement across monitors, sway-accent theming) are **Sway-specific** because they rely on `swaymsg` IPC, `swaynag`, and `wl-mirror`. On non-Sway compositors (Hyprland, niri, river, …) the GUI gracefully degrades to position / mode / scale / rotate / enable-disable, which is what most users actually need.

## Getting Started

### Prerequisites

- 	**Wayland session**: This application is designed specifically for Wayland compositors. The level of support depends on which output-control tool is available — see the matrix below.

	| Compositor | Backend | Live apply | Mirror / identify / workspace placement |
	|------------|---------|:---:|:---:|
	| Sway | `swaymsg` | ✅ | ✅ (default) |
	| Hyprland / Wayfire / niri / other wlroots-style | `wlr-randr` | ✅ | ❌ (basic layout only) |
	| GNOME on Wayland | _not yet supported_ | ❌ (offline editor only) | ❌ |

	The app auto-detects the backend at startup. Sway requires a *running* sway IPC socket (`SWAYSOCK` env var pointing at an existing path) — having `swaymsg` installed is not enough, so non-Sway sessions with the sway tooling around still land on the wlr-randr fallback. If neither `swaymsg` nor `wlr-randr` is installed, kanshi_gui still works as an offline profile editor (toggle/mode actions are disabled).

	Non-Sway compositor support is community-driven: open an issue with reproduction steps if something doesn't behave the way it should.
- [**kanshi**](https://sr.ht/~emersion/kanshi/): installed and running. Neither kanshi nor its packages start it for you. Under sway, these two lines in the sway config start it at login and have it re-apply the screens after `swaymsg reload` (which resets them):

	```
	exec kanshi
	exec_always kanshictl reload
	```

	Where `kanshictl` is not available, `exec_always sh -c 'pkill -x kanshi; sleep 0.2; exec kanshi'` does the same by restarting it. When kanshi is not running, the app says so and offers to add the fitting lines for you — it shows them first, and appends them without touching the rest of the file.
- **Flutter SDK**: only to build the GUI yourself - [(Installation Guide)](https://flutter.dev/docs/get-started/install)

### Installation

Every release on the [releases page](https://github.com/nurkert/kanshi_gui/releases/latest) carries the same build in four shapes, for x86_64 and arm64, plus a `SHA256SUMS` file (`sha256sum -c SHA256SUMS --ignore-missing` checks what you downloaded). They are built against glibc 2.31, so they run on Debian 11 / Ubuntu 20.04 and anything newer. All of them need **kanshi** and GTK 3 at run time; **sway**, **wl-mirror** and **wlr-randr** are optional.

**One command, on any distribution:**
```bash
curl -fsSL https://nurkert.github.io/kanshi_gui/install | sh
```
It finds your distribution and installs the newest release the way that distribution does it: `apt` on Debian, Ubuntu and derivatives (and it registers the APT repository `apt.nurkert.de`, so later versions come with your regular updates), `dnf` on Fedora, `zypper` on openSUSE, a `pacman` package built from the release's `PKGBUILD` on Arch, and the release archive into `~/.local` anywhere else. It shows every step and asks before it changes anything, checks every download against `SHA256SUMS`, and calls `sudo` only for the package step. Options go after `sh -s --`:
```bash
curl -fsSL https://nurkert.github.io/kanshi_gui/install | sh -s -- --dry-run     # only show what it would do
curl -fsSL https://nurkert.github.io/kanshi_gui/install | sh -s -- --uninstall   # remove it again
```
`--yes` answers its one question (needed without a terminal), `--version 2.5.0+64` picks a release, `--method apt|rpm|pkgbuild|tarball` and `--prefix DIR` overrule what it detected. To read it first: [`install.sh`](install.sh) is the same file, byte for byte.

**By hand**, the same files:

1. **Debian, Ubuntu and derivatives** — a `.deb` from the releases page:
```bash
sudo apt install ./kanshi-gui_*_amd64.deb
```
   Remove it with `sudo apt remove kanshi-gui` — the **package** name has a hyphen. The older `curl -fsSL https://apt.nurkert.de/install/kanshi-gui | sudo sh` still works and only sets up the APT repository.

2. **Fedora, openSUSE and other rpm distributions** — the `.rpm` from the releases page:
```bash
sudo dnf install ./kanshi-gui-*.x86_64.rpm          # Fedora
sudo zypper install --allow-unsigned-rpm ./kanshi-gui-*.x86_64.rpm   # openSUSE
```
   The package is not signed; `zypper` asks before installing it. Remove it with `sudo dnf remove kanshi-gui` / `sudo zypper remove kanshi-gui`.

3. **AppImage** — nothing to install:
```bash
chmod +x kanshi-gui-*-x86_64.AppImage
./kanshi-gui-*-x86_64.AppImage
```
   The workspace helper and the mirror launcher are what kanshi runs from its config while the app is closed, so they have to exist outside the AppImage. `./kanshi-gui-*.AppImage --install-helpers` copies them into `~/.local/bin` (which has to be on the `PATH` kanshi is started with) and the helper's systemd user unit into `~/.local/share/systemd/user`, switched off; `--remove-helpers` takes them out again. Run `--install-helpers` once more after updating the AppImage. Without them the app works as before and simply does not offer what needs them. GTK 3 is not bundled; it comes from your system.

4. **Any distribution** — the tarball, with an install script:
```bash
tar xf kanshi-gui-*-linux-x86_64.tar.gz
cd kanshi-gui-*/
sudo ./install.sh                         # into /usr/local
PREFIX="$HOME/.local" ./install.sh        # or just for you, no root
```
   `./uninstall.sh` with the same `PREFIX` removes exactly what was installed. `PREFIX/bin` has to be on the `PATH` kanshi is started with; the script says so when it is not.

5. **From source** — with the [Flutter SDK](https://flutter.dev/docs/get-started/install) and the GTK 3 development files:
```bash
git clone https://github.com/nurkert/kanshi_gui
cd kanshi_gui
make
sudo make install          # PREFIX=/usr/local by default; DESTDIR is honoured
```
   `sudo make uninstall` removes it again, `make test` runs the analyzer and the tests, and `make deb`, `make rpm`, `make appimage`, `make tarball` (or `make packages` for all of them) build the packages above into `build/dist/`. `make help` lists everything.

On arm64 the files are called `…_arm64.deb`, `….aarch64.rpm`, `…-aarch64.AppImage` and `…-linux-aarch64.tar.gz`.

If you had switched the workspace helper on, turn it off before removing the app — a package removal runs as root and cannot reach the per-user service:
```bash
systemctl --user disable --now kanshi-gui-workspaces.service
```

There is no Flatpak: the app has to reach the compositor's IPC socket, kanshi's control socket, the processes of your session and your kanshi config, and a sandbox with a hole for each of those protects nothing.

# License

Copyright (C) 2025 nurkert - This project is licensed under the terms of the [GNU General Public License v3.0](LICENSE).
