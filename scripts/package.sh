#!/usr/bin/env bash
# package.sh — build kanshi_gui once, stage ONE install tree, and cut every
# package format from that tree.
#
# One tree, because four hand-maintained payload lists drift: a file added to
# the .deb and forgotten in the tarball is a bug nobody sees until a user on
# another distribution reports it. Every format below is a different wrapper
# around build/stage/<arch>/usr, and the rpm build fails outright when the
# tree holds a file its spec does not list.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="kanshi_gui"
# The Debian package name, and by now the name of every other artifact too.
# An external APT repository picks the .deb up by this name — do not change it.
PKG_NAME="kanshi-gui"
PACKAGING_DIR="$ROOT_DIR/packaging"
DIST_DIR="$ROOT_DIR/build/dist"
TOOLS_DIR="$ROOT_DIR/build/tools"

# ── Pinned AppImage tooling ────────────────────────────────────────────────
# Both projects also publish a moving "continuous" release. A release build
# that downloads whatever is current that day cannot be reproduced, and a
# checksum cannot be pinned against a file that is rebuilt upstream at will —
# so these are the last TAGGED releases, verified by sha256 after download.
# Bumping them is a deliberate edit of the lines below. Keyed by `uname -m`.
APPIMAGETOOL_VERSION="1.9.1"
declare -A APPIMAGETOOL_SHA256=(
  [x86_64]="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
  [aarch64]="f0837e7448a0c1e4e650a93bb3e85802546e60654ef287576f46c71c126a9158"
)
APPIMAGE_RUNTIME_VERSION="20251108"
declare -A APPIMAGE_RUNTIME_SHA256=(
  [x86_64]="2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"
  [aarch64]="00cbdfcf917cc6c0ff6d3347d59e0ca1f7f45a6df1a428a0d6d8a78664d87444"
)

usage() {
  cat <<'EOF'
Usage: scripts/package.sh [options]

Builds the Flutter bundle and the workspace helper, stages one install tree
under build/stage/<arch>/usr and writes the requested packages to build/dist/.

  --formats LIST     comma-separated: deb, rpm, appimage, tar — or "none" to
                     stop after staging. Default: every format this machine
                     has the tools for. Asking for a format whose tool is
                     missing is an error.
  --arch ARCH        amd64 (x86_64) or arm64 (aarch64). Default: this machine.
  --bundle-dir DIR   use a prebuilt Flutter bundle instead of building one
  --daemon-bin FILE  use a prebuilt kanshi-gui-workspaced instead of compiling
  --skip-build       package the tree an earlier run staged; build nothing
  --list-artifacts   print the files the given options would produce, and exit
  -h, --help         this text

Artifacts (version 2.4.1+63 on x86_64 as the example):
  kanshi-gui_2.4.1+63_amd64.deb
  kanshi-gui-2.4.1-63.x86_64.rpm
  kanshi-gui-2.4.1-x86_64.AppImage
  kanshi-gui-2.4.1-linux-x86_64.tar.gz
  SHA256SUMS   (over everything in build/dist/)

build/dist/ keeps one artifact per format and architecture: building a new
version removes the previous version's package of the same kind.

Environment:
  APPIMAGETOOL       an appimagetool to use instead of PATH / the download
  APPIMAGE_RUNTIME   a type-2 runtime file for the TARGET architecture, to use
                     instead of the download
EOF
}

die() {
  echo "package.sh: $*" >&2
  exit 1
}

have() { command -v "$1" >/dev/null 2>&1; }

# ── Arguments ──────────────────────────────────────────────────────────────
BUNDLE_DIR_OVERRIDE=""
ARCH_OVERRIDE=""
DAEMON_BIN_OVERRIDE=""
FORMATS_ARG=""
SKIP_BUILD=0
LIST_ONLY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --formats | --arch | --bundle-dir | --daemon-bin)
      [[ -n ${2:-} ]] || die "Missing value for $1"
      case "$1" in
        --formats) FORMATS_ARG="$2" ;;
        --arch) ARCH_OVERRIDE="$2" ;;
        --bundle-dir) BUNDLE_DIR_OVERRIDE="$2" ;;
        --daemon-bin) DAEMON_BIN_OVERRIDE="$2" ;;
      esac
      shift 2
      ;;
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --list-artifacts)
      LIST_ONLY=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1 (see --help)"
      ;;
  esac
done

if [[ $SKIP_BUILD -eq 1 && (-n "$BUNDLE_DIR_OVERRIDE" || -n "$DAEMON_BIN_OVERRIDE") ]]; then
  die "--skip-build reuses the staged tree; it cannot be combined with --bundle-dir or --daemon-bin."
fi

# ── Architecture ───────────────────────────────────────────────────────────
# Every format spells the same two machines differently. This table is the
# only place that knows it.
#   DEB_ARCH    dpkg's name, and the name of the stage directory
#   UNAME_ARCH  the kernel's name: rpm, AppImage and tarball use it
#   ELF_MACHINE what `readelf -h` prints, to catch a bundle for the wrong CPU
normalise_arch() {
  case "$1" in
    amd64 | x86_64) echo amd64 ;;
    arm64 | aarch64) echo arm64 ;;
    *) echo "$1" ;;
  esac
}

HOST_UNAME_ARCH="$(uname -m)"
HOST_ARCH="$(normalise_arch "$HOST_UNAME_ARCH")"
DEB_ARCH="$(normalise_arch "${ARCH_OVERRIDE:-$HOST_ARCH}")"
case "$DEB_ARCH" in
  amd64)
    FLUTTER_ARCH="x64"
    TARGET_PLATFORM="linux-x64"
    UNAME_ARCH="x86_64"
    ELF_MACHINE="Advanced Micro Devices X86-64"
    ;;
  arm64)
    FLUTTER_ARCH="arm64"
    TARGET_PLATFORM="linux-arm64"
    UNAME_ARCH="aarch64"
    ELF_MACHINE="AArch64"
    ;;
  *)
    # 32-bit ARM used to be accepted here and could never have worked: Flutter
    # has no linux-arm32 desktop target.
    die "Unsupported architecture: $DEB_ARCH (supported: amd64, arm64)"
    ;;
esac

# ── Version ────────────────────────────────────────────────────────────────
# pubspec.yaml is the only source: "2.4.1+63" is marketing version 2.4.1,
# build 63. The .deb carries the whole string, the rpm splits it into
# Version/Release, the AppImage and the tarball carry the marketing version.
VERSION_FULL="$(sed -n 's/^version:[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$ROOT_DIR/pubspec.yaml" | head -n 1)"
if [[ ! "$VERSION_FULL" =~ ^[0-9]+(\.[0-9]+)*(\+[0-9]+)?$ ]]; then
  # rpm forbids "-" in a version and the file names are built from it, so a
  # shape this script has not seen is refused rather than guessed at.
  die "pubspec.yaml version '$VERSION_FULL' is not of the form 1.2.3+45."
fi
VERSION="${VERSION_FULL%%+*}"
if [[ "$VERSION_FULL" == *+* ]]; then
  BUILD_NUMBER="${VERSION_FULL##*+}"
else
  BUILD_NUMBER="1"
fi

STAGE_DIR="$ROOT_DIR/build/stage/$DEB_ARCH"
WORK_DIR="$ROOT_DIR/build/package-work/$DEB_ARCH"
BUNDLE_REL="usr/lib/$APP_NAME"

DEB_FILE="$DIST_DIR/${PKG_NAME}_${VERSION_FULL}_${DEB_ARCH}.deb"
RPM_FILE="$DIST_DIR/${PKG_NAME}-${VERSION}-${BUILD_NUMBER}.${UNAME_ARCH}.rpm"
APPIMAGE_FILE="$DIST_DIR/${PKG_NAME}-${VERSION}-${UNAME_ARCH}.AppImage"
TAR_FILE="$DIST_DIR/${PKG_NAME}-${VERSION}-linux-${UNAME_ARCH}.tar.gz"

artifact_for() {
  case "$1" in
    deb) echo "$DEB_FILE" ;;
    rpm) echo "$RPM_FILE" ;;
    appimage) echo "$APPIMAGE_FILE" ;;
    tar) echo "$TAR_FILE" ;;
  esac
}

# ── Formats ────────────────────────────────────────────────────────────────
# Prints why this machine cannot build the format; prints nothing if it can.
format_blocker() {
  case "$1" in
    deb)
      have dpkg-deb || echo "dpkg-deb not found (install dpkg; on Debian/Ubuntu: dpkg-dev)"
      ;;
    rpm)
      if ! have rpmbuild; then
        echo "rpmbuild not found (install rpm-build; on Debian/Ubuntu the package is called rpm)"
      elif ! have readelf; then
        echo "readelf not found (install binutils) — the rpm's library requirements are read from the binaries"
      fi
      ;;
    appimage)
      if [[ -z "${APPIMAGETOOL:-}" ]] && ! have appimagetool && ! have curl && ! have wget; then
        echo "no appimagetool on PATH and neither curl nor wget to download it"
      elif ! have sha256sum; then
        echo "sha256sum not found (install coreutils)"
      elif ! have file; then
        # appimagetool stops with "file command is missing but required" —
        # after the download, at the very end of a build. Said here instead.
        echo "file not found (install the package called file) — appimagetool needs it"
      fi
      ;;
    tar)
      if ! have tar; then
        echo "tar not found"
      elif ! have gzip; then
        echo "gzip not found"
      fi
      ;;
  esac
}

FORMATS=()
if [[ -z "$FORMATS_ARG" ]]; then
  for f in deb rpm appimage tar; do
    why="$(format_blocker "$f")"
    if [[ -z "$why" ]]; then
      FORMATS+=("$f")
    elif [[ $LIST_ONLY -eq 0 ]]; then
      echo "Skipping $f: $why" >&2
    fi
  done
elif [[ "$FORMATS_ARG" != "none" ]]; then
  IFS=',' read -r -a requested <<<"$FORMATS_ARG"
  for f in "${requested[@]}"; do
    f="${f//[[:space:]]/}"
    [[ -n "$f" ]] || continue
    # The Makefile calls the tarball "tarball"; accept both spellings.
    [[ "$f" == "tarball" ]] && f="tar"
    case "$f" in
      deb | rpm | appimage | tar) ;;
      *) die "Unknown format '$f' (known: deb, rpm, appimage, tar, none)" ;;
    esac
    # Asked for by name: a missing tool is an error, not a silent omission.
    # A release that quietly ships three formats out of four cannot be
    # corrected under the same tag.
    why="$(format_blocker "$f")"
    if [[ -n "$why" && $LIST_ONLY -eq 0 ]]; then
      die "Cannot build '$f': $why"
    fi
    FORMATS+=("$f")
  done
fi

if [[ $LIST_ONLY -eq 1 ]]; then
  for f in "${FORMATS[@]+"${FORMATS[@]}"}"; do
    artifact_for "$f"
  done
  exit 0
fi

# ── Build ──────────────────────────────────────────────────────────────────
required_stage_files=(
  "usr/bin/$APP_NAME"
  "usr/bin/kanshi-gui-workspaced"
  "usr/bin/kanshi-gui-mirror"
  "$BUNDLE_REL/$APP_NAME"
  "$BUNDLE_REL/kanshi-gui-workspaced"
  "$BUNDLE_REL/lib/libflutter_linux_gtk.so"
  "$BUNDLE_REL/lib/libapp.so"
  "$BUNDLE_REL/data/icudtl.dat"
  "usr/lib/systemd/user/kanshi-gui-workspaces.service"
  "usr/share/applications/$APP_NAME.desktop"
  "usr/share/pixmaps/$APP_NAME.png"
  "usr/share/icons/hicolor/512x512/apps/$APP_NAME.png"
)

elf_machine() {
  LC_ALL=C readelf -h "$1" 2>/dev/null | sed -n 's/^[[:space:]]*Machine:[[:space:]]*//p'
}

stage_tree() {
  local bundle_dir daemon_dest
  # Staged next to the real tree and swapped in at the very end. A build that
  # dies halfway must not leave something that `--skip-build` and `make
  # install` would take for a finished tree — and a --daemon-bin that points
  # into the previous tree has to survive until it has been copied.
  local stage="$STAGE_DIR.tmp"

  if [[ -n "$BUNDLE_DIR_OVERRIDE" ]]; then
    [[ -d "$BUNDLE_DIR_OVERRIDE" ]] || die "Provided bundle directory does not exist: $BUNDLE_DIR_OVERRIDE"
    echo "Skipping Flutter build and using bundle from $BUNDLE_DIR_OVERRIDE"
    bundle_dir="$BUNDLE_DIR_OVERRIDE"
  else
    # Flutter cannot cross-compile Linux desktop binaries, so the host has to
    # be the target. Checked here to keep the failure out of the depths of
    # the Flutter tool, where it reads far less clearly.
    if [[ "$HOST_ARCH" != "$DEB_ARCH" ]]; then
      die "Requested architecture ($DEB_ARCH) does not match this machine ($HOST_UNAME_ARCH).
Flutter does not cross-build Linux desktop binaries. Run this on a $DEB_ARCH
host (or an emulated container/VM), or pass --bundle-dir and --daemon-bin with
a bundle and helper that were built on one."
    fi
    have flutter || die "flutter not found in PATH."
    echo "Building Flutter bundle for ${TARGET_PLATFORM}…"
    (cd "$ROOT_DIR" && flutter build linux --release --target-platform="$TARGET_PLATFORM")
    bundle_dir="$ROOT_DIR/build/linux/$FLUTTER_ARCH/release/bundle"
  fi
  [[ -x "$bundle_dir/$APP_NAME" ]] || die "No Flutter bundle for $FLUTTER_ARCH at $bundle_dir"

  echo "Staging the install tree in $STAGE_DIR…"
  rm -rf "$stage"
  mkdir -p \
    "$stage/$BUNDLE_REL" \
    "$stage/usr/lib/systemd/user" \
    "$stage/usr/bin" \
    "$stage/usr/share/applications" \
    "$stage/usr/share/pixmaps" \
    "$stage/usr/share/icons/hicolor/512x512/apps"

  cp -R "$bundle_dir"/. "$stage/$BUNDLE_REL/"

  # Launcher script
  cat >"$stage/usr/bin/$APP_NAME" <<'EOS'
#!/bin/sh
exec /usr/lib/kanshi_gui/kanshi_gui "$@"
EOS

  # ── Workspace helper ─────────────────────────────────────────────────────
  # A standalone Dart executable, not a mode of the GUI: the Flutter binary
  # drags a GTK window and a rendering engine behind it, and this thing has to
  # run for the whole session without one. It shares the app's domain code, so
  # the two cannot disagree about where a workspace belongs.
  #
  # The unit file ships DISABLED. A package that starts rearranging a
  # stranger's workspaces the moment it is installed is exactly what got this
  # app deleted off a colleague's laptop once; the switch lives in the app,
  # per user. No format below enables it — not the scriptlets, not
  # install.sh, not the AppImage's --install-helpers.
  daemon_dest="$stage/$BUNDLE_REL/kanshi-gui-workspaced"
  if [[ -n "$DAEMON_BIN_OVERRIDE" ]]; then
    [[ -x "$DAEMON_BIN_OVERRIDE" ]] || die "Provided daemon binary is not executable: $DAEMON_BIN_OVERRIDE"
    echo "Using prebuilt workspace helper from $DAEMON_BIN_OVERRIDE"
    cp "$DAEMON_BIN_OVERRIDE" "$daemon_dest"
  else
    # `dart compile exe` produces a binary for the HOST, so cross-packaging
    # has to be handed one that was built on the target — the same constraint
    # the Flutter bundle above lives under.
    if [[ "$HOST_ARCH" != "$DEB_ARCH" ]]; then
      die "Cross-packaging for $DEB_ARCH needs --daemon-bin with a helper built on that architecture."
    fi
    have dart || die "dart not found in PATH (needed for the workspace helper)."
    echo "Compiling the workspace helper…"
    (cd "$ROOT_DIR" && dart compile exe "bin/kanshi_gui_workspaced.dart" -o "$daemon_dest")
  fi

  cat >"$stage/usr/bin/kanshi-gui-workspaced" <<'EOS'
#!/bin/sh
exec /usr/lib/kanshi_gui/kanshi-gui-workspaced "$@"
EOS

  # ── Mirror launcher ──────────────────────────────────────────────────────
  # The `exec` line the app writes into a kanshi profile for a mirrored
  # screen goes through this instead of calling wl-mirror directly: kanshi
  # re-runs every exec line on reload, and a second wl-mirror on the same
  # output breaks the first. The script is the guard the config line cannot
  # carry.
  cp "$ROOT_DIR/bin/kanshi-gui-mirror" "$stage/usr/bin/kanshi-gui-mirror"

  cp "$ROOT_DIR/debian/systemd/kanshi-gui-workspaces.service" \
    "$stage/usr/lib/systemd/user/"

  # Desktop file and icons
  cp "$ROOT_DIR/debian/gui/$APP_NAME.desktop" "$stage/usr/share/applications/"
  cp "$ROOT_DIR/assets/$APP_NAME.png" "$stage/usr/share/pixmaps/"
  cp "$ROOT_DIR/assets/$APP_NAME.png" "$stage/usr/share/icons/hicolor/512x512/apps/$APP_NAME.png"

  # Modes are set here, once, rather than trusted from the build: a build
  # host with umask 077 would otherwise produce packages whose files only
  # root can read, and every format copies these bits verbatim.
  chmod -R u=rwX,go=rX "$stage"
  chmod 755 \
    "$stage/usr/bin/$APP_NAME" \
    "$stage/usr/bin/kanshi-gui-workspaced" \
    "$stage/usr/bin/kanshi-gui-mirror" \
    "$stage/$BUNDLE_REL/$APP_NAME" \
    "$daemon_dest"
  chmod 644 \
    "$stage/usr/lib/systemd/user/kanshi-gui-workspaces.service" \
    "$stage/usr/share/applications/$APP_NAME.desktop" \
    "$stage/usr/share/pixmaps/$APP_NAME.png" \
    "$stage/usr/share/icons/hicolor/512x512/apps/$APP_NAME.png"

  # Checked before the swap: a bundle for the wrong CPU must not replace a
  # good tree on its way to being refused.
  verify_stage "$stage"
  rm -rf "$STAGE_DIR"
  mv "$stage" "$STAGE_DIR"
}

# Everything a format relies on, checked once against the tree instead of
# discovered by whichever user installs the broken package first.
verify_stage() {
  local tree="$1" rel machine f count key
  [[ -d "$tree/usr" ]] || die "No staged tree at $tree — run without --skip-build first (or \`make build\`)."
  for rel in "${required_stage_files[@]}"; do
    [[ -f "$tree/$rel" ]] || die "Staged tree is incomplete: $rel is missing."
  done
  [[ -d "$tree/$BUNDLE_REL/data/flutter_assets" ]] || die "Staged tree is incomplete: $BUNDLE_REL/data/flutter_assets is missing."

  # A prebuilt bundle for the other CPU packages without complaint and fails
  # on the user's machine with "Exec format error".
  if have readelf; then
    for f in "$BUNDLE_REL/$APP_NAME" "$BUNDLE_REL/kanshi-gui-workspaced"; do
      machine="$(elf_machine "$tree/$f")"
      [[ "$machine" == "$ELF_MACHINE" ]] || die "$f is built for '${machine:-not an ELF file}', but --arch $DEB_ARCH needs '$ELF_MACHINE'."
    done
  else
    echo "readelf not found: not checking that the binaries are built for $DEB_ARCH." >&2
  fi

  # install.sh and the AppImage's --install-helpers rewrite these absolute
  # paths for other prefixes with a plain text substitution. If one of the
  # files changes shape, the substitution matches nothing and still exits 0 —
  # and the result is a unit pointing at a path that does not exist. So the
  # shape is asserted here, at build time.
  count="$(grep -c "^exec /usr/lib/$APP_NAME/" "$tree/usr/bin/$APP_NAME" "$tree/usr/bin/kanshi-gui-workspaced" | awk -F: '{n += $NF} END {print n + 0}' || true)"
  [[ "$count" == "2" ]] || die "The launcher scripts no longer exec /usr/lib/$APP_NAME/…; packaging/tarball/install.sh rewrites that line."
  grep -q "^Exec=/usr/bin/$APP_NAME\$" "$tree/usr/share/applications/$APP_NAME.desktop" ||
    die "debian/gui/$APP_NAME.desktop no longer has 'Exec=/usr/bin/$APP_NAME'; install.sh and the AppImage rewrite that line."
  for key in ConditionPathExists ExecStart; do
    grep -q "^$key=/usr/lib/$APP_NAME/kanshi-gui-workspaced\$" "$tree/usr/lib/systemd/user/kanshi-gui-workspaces.service" ||
      die "The unit no longer has '$key=/usr/lib/$APP_NAME/kanshi-gui-workspaced'; install.sh and the AppImage's AppRun rewrite that line."
  done
}

# ── .deb ───────────────────────────────────────────────────────────────────
build_deb() {
  local pkg_dir="$WORK_DIR/deb/${PKG_NAME}_${VERSION_FULL}"
  echo "Assembling Debian package…"
  rm -rf "$WORK_DIR/deb"
  mkdir -p "$pkg_dir/DEBIAN"
  cp -a "$STAGE_DIR/usr" "$pkg_dir/usr"

  cat >"$pkg_dir/DEBIAN/control" <<EOS
Package: $PKG_NAME
Version: $VERSION_FULL
Architecture: $DEB_ARCH
Maintainer: nurkert
Priority: optional
Section: utils
Homepage: https://github.com/nurkert/kanshi_gui
Depends: kanshi, libc6, libstdc++6, libgcc-s1, libgtk-3-0, libglib2.0-0, libgdk-pixbuf-2.0-0 | libgdk-pixbuf2.0-0, libpango-1.0-0, libpangocairo-1.0-0, libatk1.0-0, libatk-bridge2.0-0, libharfbuzz0b, libcairo2, libepoxy0, libdbus-1-3, zlib1g
Recommends: sway, wl-mirror, wlr-randr
Description: A simple GUI for kanshi.
 A Flutter-based GUI to create, edit and switch kanshi monitor profiles.
 .
 Includes an optional per-user helper service that keeps sway workspaces on
 the screens you assigned them to, at login and on every hotplug. It is
 installed switched off; turn it on under Workspaces in the app.
EOS

  cat >"$pkg_dir/DEBIAN/postinst" <<'EOS'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q /usr/share/icons/hicolor
fi
exit 0
EOS
  chmod 755 "$pkg_dir/DEBIAN/postinst"

  cat >"$pkg_dir/DEBIAN/postrm" <<'EOS'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q /usr/share/icons/hicolor
fi
exit 0
EOS
  chmod 755 "$pkg_dir/DEBIAN/postrm"

  # -Zxz is what the release container (bullseye) picks by itself. It is
  # spelled out because Ubuntu's dpkg defaults to zstd, and a .deb built
  # there does not unpack on Debian 11 or Pi OS Bullseye — the systems the
  # glibc 2.31 build exists for.
  dpkg-deb --root-owner-group -Zxz --build "$pkg_dir" "$DEB_FILE"
}

# ── .rpm ───────────────────────────────────────────────────────────────────
# Library requirements, read from the binaries instead of written down.
#
# Package NAMES differ between Fedora and openSUSE (gtk3 / libgtk-3-0), but
# both generate the same soname capabilities — "libgtk-3.so.0()(64bit)" — for
# every library they ship, and that is what an rpm built by rpm's own
# dependency generator would require. The generator is switched off in the
# spec (it would also make the package PROVIDE Flutter's private libraries to
# the whole system), so the list is produced here: every NEEDED entry of
# every ELF file in the tree, minus the libraries the tree ships itself.
rpm_elf_requires() {
  local f marker class needed shipped
  # rpm marks 64-bit capabilities with "(64bit)" and leaves 32-bit ones bare.
  # Both supported targets are ELF64, x86_64 and aarch64 alike.
  class="$(LC_ALL=C readelf -h "$STAGE_DIR/$BUNDLE_REL/$APP_NAME" | sed -n 's/^[[:space:]]*Class:[[:space:]]*//p')"
  case "$class" in
    ELF64) marker="()(64bit)" ;;
    ELF32) marker="" ;;
    *) die "Cannot tell the ELF class of $BUNDLE_REL/$APP_NAME (readelf says '$class')." ;;
  esac

  needed="$(
    find "$STAGE_DIR/usr" -type f -print0 |
      while IFS= read -r -d '' f; do
        # Only ELF files; readelf is noisy about everything else.
        [[ "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" == "7f454c46" ]] || continue
        LC_ALL=C readelf -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p'
      done | LC_ALL=C sort -u
  )"
  shipped="$(find "$STAGE_DIR/usr" -type f \( -name '*.so' -o -name '*.so.*' \) -exec basename {} \; | LC_ALL=C sort -u)"

  # A dependency-free rpm installs everywhere and starts nowhere. If the
  # parsing above ever comes back empty, that is a broken build, not a
  # self-contained one.
  grep -qx 'libc.so.6' <<<"$needed" || die "Could not read the library requirements of the binaries (no libc.so.6 among the NEEDED entries)."

  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    grep -qxF "$f" <<<"$shipped" && continue
    echo "Requires:       ${f}${marker}"
  done <<<"$needed"
}

build_rpm() {
  local work="$WORK_DIR/rpm" spec requires line
  echo "Assembling RPM package…"
  rm -rf "$work"
  mkdir -p "$work/SPECS" "$work/out"
  spec="$work/SPECS/$PKG_NAME.spec"
  requires="$(rpm_elf_requires)"

  # Filled in by plain string replacement — no sed, so no character in a
  # version or a library name needs escaping.
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "@ELF_REQUIRES@" ]]; then
      printf '%s\n' "$requires"
      continue
    fi
    line="${line//@VERSION@/$VERSION}"
    line="${line//@RELEASE@/$BUILD_NUMBER}"
    printf '%s\n' "$line"
  done <"$PACKAGING_DIR/rpm/$PKG_NAME.spec.in" >"$spec"

  # --target, because this may run on an x86_64 machine over a tree that was
  # built on arm64. Nothing is compiled in the spec, so the target only
  # decides the architecture written into the package header.
  rpmbuild -bb --target "$UNAME_ARCH" \
    --define "_topdir $work" \
    --define "_rpmdir $work/out" \
    --define "_rpmfilename %%{NAME}-%%{VERSION}-%%{RELEASE}.%%{ARCH}.rpm" \
    --define "kg_stage $STAGE_DIR" \
    --define "kg_license $ROOT_DIR/LICENSE" \
    --buildroot "$work/BUILDROOT" \
    "$spec"

  local built="$work/out/${PKG_NAME}-${VERSION}-${BUILD_NUMBER}.${UNAME_ARCH}.rpm"
  [[ -f "$built" ]] || die "rpmbuild did not produce $built"
  cp "$built" "$RPM_FILE"
}

# ── AppImage ───────────────────────────────────────────────────────────────
sha256_of() { sha256sum "$1" | awk '{print $1}'; }

# fetch URL DEST SHA256 — download once into build/tools, verify, reuse.
fetch_verified() {
  local url="$1" dest="$2" want="$3" tmp
  if [[ -f "$dest" && "$(sha256_of "$dest")" == "$want" ]]; then
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  tmp="$dest.part"
  rm -f "$tmp"
  echo "Downloading $url"
  # Retried here as well as by the caller's CI: a download that fails once on
  # a tag build costs a version number.
  if have curl; then
    curl -fsSL --retry 5 --retry-delay 5 --retry-connrefused -o "$tmp" "$url" || die "Download failed: $url"
  else
    wget -q --tries=5 --waitretry=5 -O "$tmp" "$url" || die "Download failed: $url"
  fi
  if [[ "$(sha256_of "$tmp")" != "$want" ]]; then
    rm -f "$tmp"
    die "Checksum mismatch for $url — expected $want. The pinned versions at the top of scripts/package.sh need a look."
  fi
  mv -f "$tmp" "$dest"
}

build_appimage() {
  local appdir="$WORK_DIR/appimage/AppDir" tool runtime line
  echo "Assembling AppImage…"
  rm -rf "$WORK_DIR/appimage"
  mkdir -p "$appdir"
  cp -a "$STAGE_DIR/usr" "$appdir/usr"

  # The two /usr/bin wrappers exec a fixed /usr/lib path. Inside an AppImage
  # that path belongs to the HOST — it would start whatever copy is installed
  # there, or nothing. AppRun starts the bundled binaries directly, so the
  # wrappers are left out rather than shipped as a trap.
  rm -f "$appdir/usr/bin/$APP_NAME" "$appdir/usr/bin/kanshi-gui-workspaced"

  # Desktop integration tools (AppImageLauncher, appimaged, Gear Lever)
  # replace Exec= with the AppImage's own location and expect a bare command
  # name to start from.
  sed "s|^Exec=/usr/bin/$APP_NAME\$|Exec=$APP_NAME|" \
    "$STAGE_DIR/usr/share/applications/$APP_NAME.desktop" >"$appdir/$APP_NAME.desktop"
  cp "$appdir/$APP_NAME.desktop" "$appdir/usr/share/applications/$APP_NAME.desktop"
  cp "$ROOT_DIR/assets/$APP_NAME.png" "$appdir/$APP_NAME.png"
  ln -s "$APP_NAME.png" "$appdir/.DirIcon"
  mkdir -p "$appdir/usr/share/licenses/$PKG_NAME"
  cp "$ROOT_DIR/LICENSE" "$appdir/usr/share/licenses/$PKG_NAME/LICENSE"

  while IFS= read -r line || [[ -n "$line" ]]; do
    printf '%s\n' "${line//@VERSION@/$VERSION_FULL}"
  done <"$PACKAGING_DIR/appimage/AppRun" >"$appdir/AppRun"
  chmod 755 "$appdir/AppRun"

  # appimagetool runs on THIS machine; the runtime it prepends to the image
  # runs on the USER's. When cross-packaging those are two architectures, so
  # the runtime is fetched for the target and handed over explicitly instead
  # of letting appimagetool download one for whatever it guesses.
  if [[ -n "${APPIMAGE_RUNTIME:-}" ]]; then
    runtime="$APPIMAGE_RUNTIME"
    [[ -f "$runtime" ]] || die "APPIMAGE_RUNTIME does not exist: $runtime"
  else
    runtime="$TOOLS_DIR/appimage-runtime-${APPIMAGE_RUNTIME_VERSION}-${UNAME_ARCH}"
    fetch_verified \
      "https://github.com/AppImage/type2-runtime/releases/download/${APPIMAGE_RUNTIME_VERSION}/runtime-${UNAME_ARCH}" \
      "$runtime" "${APPIMAGE_RUNTIME_SHA256[$UNAME_ARCH]}"
  fi

  if [[ -n "${APPIMAGETOOL:-}" ]]; then
    tool="$APPIMAGETOOL"
    [[ -x "$tool" ]] || die "APPIMAGETOOL is not executable: $tool"
  elif have appimagetool; then
    tool="$(command -v appimagetool)"
  else
    [[ -n "${APPIMAGETOOL_SHA256[$HOST_UNAME_ARCH]:-}" ]] || die "No pinned appimagetool for this machine ($HOST_UNAME_ARCH); install one or set APPIMAGETOOL."
    tool="$TOOLS_DIR/appimagetool-${APPIMAGETOOL_VERSION}-${HOST_UNAME_ARCH}.AppImage"
    fetch_verified \
      "https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_VERSION}/appimagetool-${HOST_UNAME_ARCH}.AppImage" \
      "$tool" "${APPIMAGETOOL_SHA256[$HOST_UNAME_ARCH]}"
    chmod 755 "$tool"
  fi

  # APPIMAGE_EXTRACT_AND_RUN: appimagetool is itself an AppImage, and the
  # release container has no FUSE to mount it with. ARCH: the AppDir holds
  # nothing appimagetool could not guess from, but a wrong guess is silent.
  # --no-appstream: there is no AppStream metadata to validate, and the
  # validator is one more tool whose absence or opinion could fail a release.
  ARCH="$UNAME_ARCH" APPIMAGE_EXTRACT_AND_RUN=1 "$tool" \
    --no-appstream --runtime-file "$runtime" "$appdir" "$APPIMAGE_FILE"
  chmod 755 "$APPIMAGE_FILE"
}

# ── Tarball ────────────────────────────────────────────────────────────────
build_tar() {
  local work="$WORK_DIR/tar" top line
  top="$work/${PKG_NAME}-${VERSION}"
  echo "Assembling tarball…"
  rm -rf "$work"
  mkdir -p "$top"
  cp -a "$STAGE_DIR/usr" "$top/usr"
  cp "$PACKAGING_DIR/tarball/install.sh" "$PACKAGING_DIR/tarball/uninstall.sh" "$top/"
  chmod 755 "$top/install.sh" "$top/uninstall.sh"
  cp "$ROOT_DIR/LICENSE" "$top/LICENSE"
  while IFS= read -r line || [[ -n "$line" ]]; do
    printf '%s\n' "${line//@VERSION@/$VERSION_FULL}"
  done <"$PACKAGING_DIR/tarball/README" >"$top/README"
  chmod 644 "$top/LICENSE" "$top/README"
  chmod 755 "$top"

  # Owned by root in the archive whoever built it: unpacked by root, the
  # files would otherwise belong to a uid that happens to exist on the build
  # machine. gzip -n keeps the build time out of the header.
  tar -C "$work" --owner=0 --group=0 --numeric-owner --sort=name \
    -cf - "${PKG_NAME}-${VERSION}" | gzip -9n >"$TAR_FILE"
}

write_checksums() {
  # Over everything in the directory, so the file a user downloads next to
  # an artifact always knows that artifact.
  (
    cd "$DIST_DIR"
    rm -f SHA256SUMS
    find . -maxdepth 1 -type f ! -name SHA256SUMS ! -name '*.part' -printf '%f\n' |
      LC_ALL=C sort | xargs -r -d '\n' sha256sum >SHA256SUMS.part
    mv -f SHA256SUMS.part SHA256SUMS
  )
}

# ── Main ───────────────────────────────────────────────────────────────────
# A run that dies while staging leaves its half-built tree behind otherwise.
trap 'rm -rf "$STAGE_DIR.tmp"' EXIT

if [[ $SKIP_BUILD -eq 0 ]]; then
  stage_tree
else
  verify_stage "$STAGE_DIR"
fi

if [[ ${#FORMATS[@]} -eq 0 ]]; then
  echo "Staged tree ready: $STAGE_DIR (no package format requested)"
  exit 0
fi

mkdir -p "$DIST_DIR" "$WORK_DIR"
for f in "${FORMATS[@]}"; do
  # One artifact per format and architecture: the previous version's package
  # goes when this version's is built. Left lying next to it, it would be
  # listed in SHA256SUMS, uploaded by a `build/dist/*` glob, and installed by
  # whoever runs `dpkg -i build/dist/*.deb` after a version bump.
  case "$f" in
    deb) rm -f "$DIST_DIR/${PKG_NAME}"_*_"${DEB_ARCH}.deb" ;;
    rpm) rm -f "$DIST_DIR/${PKG_NAME}"-*."${UNAME_ARCH}.rpm" ;;
    appimage) rm -f "$DIST_DIR/${PKG_NAME}"-*-"${UNAME_ARCH}.AppImage" ;;
    tar) rm -f "$DIST_DIR/${PKG_NAME}"-*-linux-"${UNAME_ARCH}.tar.gz" ;;
  esac
  case "$f" in
    deb) build_deb ;;
    rpm) build_rpm ;;
    appimage) build_appimage ;;
    tar) build_tar ;;
  esac
done
write_checksums

echo
echo "Packages built in $DIST_DIR:"
for f in "${FORMATS[@]}"; do
  echo "  $(basename "$(artifact_for "$f")")"
done
echo "  SHA256SUMS"
