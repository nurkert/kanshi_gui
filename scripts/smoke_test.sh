#!/usr/bin/env bash
# smoke_test.sh — install what scripts/package.sh built and look at the result.
#
# The app cannot be started in CI: it needs a Wayland compositor. What CAN be
# checked is everything that has gone wrong with packages before or would go
# wrong silently — a file missing from one format, a dependency no
# distribution provides, a path that still says /usr after installing
# somewhere else, a unit that got enabled, a helper binary that was stripped
# and no longer starts. A failure here is a red run on a branch push; without
# it, the same failure is a release that cannot be corrected under its tag.
#
# `deb`, `rpm-dnf` and `rpm-zypper` INSTALL SYSTEM PACKAGES and are meant for
# a throwaway container. `appimage` and `tarball` only write to temporary
# directories, and `static` writes nothing.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/smoke_test.sh MODE DIST_DIR
       scripts/smoke_test.sh in-docker IMAGE MODE DIST_DIR

  static       inspect the artifacts without installing anything
               (what the release job runs; needs dpkg-deb, tar, and rpm for
               the rpm checks)
  deb          apt-get install the .deb, check, remove   (Debian / Ubuntu)
  rpm-dnf      dnf install the .rpm, check, remove       (Fedora)
  rpm-zypper   zypper install the .rpm, check, remove    (openSUSE)
  appimage     extract the AppImage; --install-helpers / --remove-helpers
               against a throwaway HOME
  tarball      install.sh / uninstall.sh into DESTDIR and into a real prefix
  installed    check a copy that something else installed under /usr (a
               distribution package built from the tarball, say); DIST_DIR
               is not read
  in-docker    run MODE inside `docker run IMAGE`, with this checkout and
               DIST_DIR mounted read-only

DIST_DIR is build/dist as scripts/package.sh leaves it. The artifacts for
this machine's architecture are picked; set SMOKE_ARCH=amd64|arm64 to inspect
another one with `static`.
EOF
}

fail() {
  echo "FAIL: $*" >&2
  exit 1
}
ok() { echo "ok: $*"; }

[[ $# -ge 1 ]] || {
  usage >&2
  exit 2
}
case "$1" in
  -h | --help)
    usage
    exit 0
    ;;
esac

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ "$1" == "in-docker" ]]; then
  [[ $# -eq 4 ]] || fail "in-docker needs IMAGE MODE DIST_DIR"
  image="$2"
  mode="$3"
  dist="$(cd "$4" && pwd)"
  # Read-only on both mounts: a test that can alter the artifacts it tests
  # proves nothing about the ones that get published.
  exec docker run --rm \
    -v "$ROOT_DIR/scripts:/src/scripts:ro" \
    -v "$dist:/dist:ro" \
    -e "SMOKE_ARCH=${SMOKE_ARCH:-}" \
    "$image" bash /src/scripts/smoke_test.sh "$mode" /dist
fi

[[ $# -eq 2 ]] || {
  usage >&2
  exit 2
}
MODE="$1"
DIST="$(cd "$2" && pwd)"

case "${SMOKE_ARCH:-$(uname -m)}" in
  amd64 | x86_64)
    DEB_ARCH=amd64
    UNAME_ARCH=x86_64
    ELF_MACHINE="Advanced Micro Devices X86-64"
    ;;
  arm64 | aarch64)
    DEB_ARCH=arm64
    UNAME_ARCH=aarch64
    ELF_MACHINE="AArch64"
    ;;
  *) fail "unsupported architecture: ${SMOKE_ARCH:-$(uname -m)}" ;;
esac

UNIT=kanshi-gui-workspaces.service

# The scripts under test call `systemctl --user` — daemon-reload, and on
# removal `disable --now`. In a container there is no user manager and that
# is a no-op. Run by hand on a developer's machine it would reach the real
# session and switch off the service of the installed package, while the test
# believes it is working in a throwaway HOME. An empty runtime directory
# leaves systemctl nothing to connect to.
if [[ "$MODE" != "static" ]]; then
  XDG_RUNTIME_DIR="$(mktemp -d)"
  export XDG_RUNTIME_DIR
  unset DBUS_SESSION_BUS_ADDRESS
fi

# Relative to the prefix. The same list for every format — that every format
# installs the same files is the claim under test.
PAYLOAD=(
  bin/kanshi_gui
  bin/kanshi-gui-workspaced
  bin/kanshi-gui-mirror
  lib/kanshi_gui/kanshi_gui
  lib/kanshi_gui/kanshi-gui-workspaced
  lib/kanshi_gui/lib/libflutter_linux_gtk.so
  lib/kanshi_gui/lib/libapp.so
  lib/kanshi_gui/data/icudtl.dat
  share/applications/kanshi_gui.desktop
  share/pixmaps/kanshi_gui.png
  share/icons/hicolor/512x512/apps/kanshi_gui.png
)
EXECUTABLES=(
  bin/kanshi_gui
  bin/kanshi-gui-workspaced
  bin/kanshi-gui-mirror
  lib/kanshi_gui/kanshi_gui
  lib/kanshi_gui/kanshi-gui-workspaced
)

# Exactly one artifact per format and architecture. Two would mean a stale
# file from an earlier version is about to be tested — or published.
one_file() {
  local matches=()
  local f
  for f in "$@"; do
    [[ -e "$f" ]] && matches+=("$f")
  done
  [[ ${#matches[@]} -eq 1 ]] || fail "expected exactly one file matching '$*', found ${#matches[@]}"
  echo "${matches[0]}"
}

retry() {
  local attempt
  for attempt in 1 2 3; do
    "$@" && return 0
    echo "attempt $attempt failed, retrying in 15s: $*" >&2
    sleep 15
  done
  return 1
}

# check_tree ROOT PREFIX UNITDIR — the files, their modes, and that every
# absolute path written into a file points into THIS installation.
check_tree() {
  local root="$1" prefix="$2" unitdir="$3" rel line
  for rel in "${PAYLOAD[@]}"; do
    [[ -f "$root$prefix/$rel" ]] || fail "missing after install: $prefix/$rel"
  done
  for rel in "${EXECUTABLES[@]}"; do
    [[ -x "$root$prefix/$rel" ]] || fail "not executable: $prefix/$rel"
  done
  [[ -d "$root$prefix/lib/kanshi_gui/data/flutter_assets" ]] || fail "missing: $prefix/lib/kanshi_gui/data/flutter_assets"
  [[ -f "$root$unitdir/$UNIT" ]] || fail "missing unit: $unitdir/$UNIT"

  local helper="$prefix/lib/kanshi_gui/kanshi-gui-workspaced"
  grep -qxF "exec $prefix/lib/kanshi_gui/kanshi_gui \"\$@\"" "$root$prefix/bin/kanshi_gui" ||
    fail "$prefix/bin/kanshi_gui does not exec $prefix/lib/kanshi_gui/kanshi_gui"
  grep -qxF "exec $helper \"\$@\"" "$root$prefix/bin/kanshi-gui-workspaced" ||
    fail "$prefix/bin/kanshi-gui-workspaced does not exec $helper"
  grep -qxF "Exec=$prefix/bin/kanshi_gui" "$root$prefix/share/applications/kanshi_gui.desktop" ||
    fail "desktop entry does not say Exec=$prefix/bin/kanshi_gui"
  grep -qxF "ExecStart=$helper" "$root$unitdir/$UNIT" || fail "unit does not say ExecStart=$helper"
  grep -qxF "ConditionPathExists=$helper" "$root$unitdir/$UNIT" || fail "unit does not say ConditionPathExists=$helper"

  # No other absolute kanshi_gui path may survive a rewrite. Comments are
  # skipped: the unit explains itself in prose.
  if [[ "$prefix" != "/usr" ]]; then
    for rel in "$prefix/bin/kanshi_gui" "$prefix/bin/kanshi-gui-workspaced" \
      "$prefix/share/applications/kanshi_gui.desktop" "$unitdir/$UNIT"; do
      line="$(grep -v '^[[:space:]]*#' "$root$rel" | grep -E '(^|[= ])/usr/(lib|bin)/kanshi' || true)"
      [[ -z "$line" ]] || fail "$rel still points at /usr: $line"
    done
  fi
  ok "files, modes and paths under ${root:+$root}$prefix"
}

# Installing must never switch the workspace service on: no enable symlink,
# anywhere a package could have put one.
check_not_enabled() {
  local d hit
  for d in "$@"; do
    [[ -d "$d" ]] || continue
    hit="$(find "$d" -name "$UNIT" -path '*.wants/*' 2>/dev/null || true)"
    [[ -z "$hit" ]] || fail "the unit was enabled by the installation: $hit"
  done
  ok "the workspace service is installed but not enabled"
}

# check_runs PREFIX [gtk] — what can be executed without a compositor.
check_runs() {
  local prefix="$1" with_gtk="${2:-}" out f
  out="$("$prefix/bin/kanshi-gui-workspaced" --help)" || fail "kanshi-gui-workspaced --help exited non-zero"
  # A stripped `dart compile exe` binary still starts and still exits 0 — as
  # a bare Dart VM, printing "Usage: dartvm …". So the text is checked, not
  # the exit code: the helper's own usage starts with its name.
  grep -q '^kanshi-gui-workspaced' <<<"$out" || fail "kanshi-gui-workspaced --help printed something else: $out"
  ok "kanshi-gui-workspaced --help runs"

  # The mirror launcher exits 64 when called without its two arguments —
  # which proves it is the script, intact, without starting wl-mirror.
  set +e
  "$prefix/bin/kanshi-gui-mirror" >/dev/null 2>&1
  local rc=$?
  set -e
  [[ $rc -eq 64 ]] || fail "kanshi-gui-mirror without arguments exited $rc, expected 64"
  ok "kanshi-gui-mirror runs"

  if [[ "$with_gtk" == "gtk" ]]; then
    # The package manager just resolved the dependencies; if the dynamic
    # linker still cannot find a library, the dependency list is wrong.
    for f in "$prefix/lib/kanshi_gui/kanshi_gui" \
      "$prefix/lib/kanshi_gui/lib/libflutter_linux_gtk.so" \
      "$prefix/lib/kanshi_gui/kanshi-gui-workspaced"; do
      out="$(ldd "$f" 2>&1)" || fail "ldd $f failed: $out"
      if grep -q 'not found' <<<"$out"; then
        fail "unresolved libraries in $f:"$'\n'"$(grep 'not found' <<<"$out")"
      fi
    done
    ok "ldd finds every library of the app, the engine and the helper"
  fi
}

check_gone() {
  local root="$1" prefix="$2" unitdir="$3" rel
  for rel in "${PAYLOAD[@]}"; do
    [[ ! -e "$root$prefix/$rel" ]] || fail "left behind after removal: $prefix/$rel"
  done
  [[ ! -e "$root$prefix/lib/kanshi_gui" ]] || fail "left behind after removal: $prefix/lib/kanshi_gui"
  [[ ! -e "$root$unitdir/$UNIT" ]] || fail "left behind after removal: $unitdir/$UNIT"
  ok "nothing left under ${root:+$root}$prefix after removal"
}

# ── static ─────────────────────────────────────────────────────────────────
mode_static() {
  local deb rpm appimage tarball listing rel out

  (cd "$DIST" && sha256sum -c --quiet SHA256SUMS) || fail "SHA256SUMS does not match the files next to it"
  ok "SHA256SUMS matches"

  deb="$(one_file "$DIST"/kanshi-gui_*_"$DEB_ARCH".deb)"
  [[ "$(dpkg-deb -f "$deb" Package)" == "kanshi-gui" ]] || fail "deb: Package is not kanshi-gui"
  [[ "$(dpkg-deb -f "$deb" Architecture)" == "$DEB_ARCH" ]] || fail "deb: Architecture is not $DEB_ARCH"
  # The APT repository picks the asset up by exactly this name.
  [[ "$(basename "$deb")" == "kanshi-gui_$(dpkg-deb -f "$deb" Version)_${DEB_ARCH}.deb" ]] ||
    fail "deb: file name does not match its Version field"
  grep -q '\bkanshi\b' <<<"$(dpkg-deb -f "$deb" Depends)" || fail "deb: does not depend on kanshi"
  listing="$(dpkg-deb -c "$deb" | awk '{print $6}')"
  for rel in "${PAYLOAD[@]}" "lib/systemd/user/$UNIT"; do
    grep -qxF "./usr/$rel" <<<"$listing" || fail "deb: ./usr/$rel is not in the package"
  done
  # A .deb compressed with zstd (Ubuntu's default) does not unpack on the
  # Debian 11 systems the glibc 2.31 build exists for.
  grep -qx 'data.tar.xz' <<<"$(ar t "$deb")" || fail "deb: payload is not xz-compressed"
  ok "deb: $(basename "$deb")"

  rpm="$(one_file "$DIST"/kanshi-gui-*."$UNAME_ARCH".rpm)"
  if command -v rpm >/dev/null 2>&1; then
    out="$(rpm -qp --queryformat '%{NAME} %{ARCH} %{LICENSE}\n' "$rpm" 2>/dev/null)"
    [[ "$out" == "kanshi-gui $UNAME_ARCH GPL-3.0-or-later" ]] || fail "rpm: header says '$out'"
    [[ "$(basename "$rpm")" == "$(rpm -qp --queryformat '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}.rpm' "$rpm" 2>/dev/null)" ]] ||
      fail "rpm: file name does not match its header"
    listing="$(rpm -qpl "$rpm" 2>/dev/null)"
    for rel in "${PAYLOAD[@]}" "lib/systemd/user/$UNIT"; do
      grep -qxF "/usr/$rel" <<<"$listing" || fail "rpm: /usr/$rel is not in the package"
    done
    # Build-id links make two Flutter apps conflict with each other.
    ! grep -q '/\.build-id/' <<<"$listing" || fail "rpm: ships /usr/lib/.build-id links"
    out="$(rpm -qp --requires "$rpm" 2>/dev/null)"
    grep -qx 'kanshi' <<<"$out" || fail "rpm: does not require kanshi"
    grep -q '^libgtk-3\.so\.0()(64bit)' <<<"$out" || fail "rpm: does not require libgtk-3.so.0()(64bit)"
    grep -q '^libc\.so\.6()(64bit)' <<<"$out" || fail "rpm: does not require libc.so.6()(64bit)"
    # Its own libraries must be neither required from the system nor offered
    # to it.
    ! grep -Eq 'libflutter_linux_gtk|libapp\.so' <<<"$out" || fail "rpm: requires a library it ships itself"
    out="$(rpm -qp --provides "$rpm" 2>/dev/null)"
    ! grep -q '\.so' <<<"$out" || fail "rpm: provides shared libraries to the system: $out"
    # Neither scriptlet may touch the service.
    out="$(rpm -qp --scripts "$rpm" 2>/dev/null)"
    ! grep -q 'systemctl' <<<"$out" || fail "rpm: a scriptlet calls systemctl"
    ok "rpm: $(basename "$rpm")"
  else
    echo "skipped: rpm header checks (no rpm on this machine); file present: $(basename "$rpm")"
  fi

  tarball="$(one_file "$DIST"/kanshi-gui-*-linux-"$UNAME_ARCH".tar.gz)"
  listing="$(tar -tzf "$tarball")"
  local top
  top="$(head -n 1 <<<"$listing")"
  top="${top%%/*}"
  [[ "$(basename "$tarball")" == "$top-linux-$UNAME_ARCH.tar.gz" ]] || fail "tarball: top directory '$top' does not match the file name"
  ! grep -qv "^$top/" <<<"$listing" || fail "tarball: entries outside $top/"
  for rel in install.sh uninstall.sh README LICENSE "usr/lib/systemd/user/$UNIT" "${PAYLOAD[@]/#/usr/}"; do
    grep -qxF "$top/$rel" <<<"$listing" || fail "tarball: $top/$rel is not in the archive"
  done
  ok "tarball: $(basename "$tarball")"

  appimage="$(one_file "$DIST"/kanshi-gui-*-"$UNAME_ARCH".AppImage)"
  [[ -x "$appimage" ]] || fail "AppImage: not executable"
  if command -v readelf >/dev/null 2>&1; then
    # The runtime at the front of the file is what the user's kernel loads.
    # appimagetool on an x86_64 build host will happily prepend an x86_64
    # runtime to an arm64 payload.
    out="$(LC_ALL=C readelf -h "$appimage" 2>/dev/null | sed -n 's/^[[:space:]]*Machine:[[:space:]]*//p')"
    [[ "$out" == "$ELF_MACHINE" ]] || fail "AppImage: runtime is for '$out', expected '$ELF_MACHINE'"
  fi
  ok "AppImage: $(basename "$appimage")"
}

# ── deb ────────────────────────────────────────────────────────────────────
mode_deb() {
  local deb
  deb="$(one_file "$DIST"/kanshi-gui_*_"$DEB_ARCH".deb)"
  dpkg-deb -I "$deb"
  dpkg-deb -c "$deb" >/dev/null

  export DEBIAN_FRONTEND=noninteractive
  retry apt-get update
  # Without Recommends: sway and friends are megabytes this test has no use
  # for. The Depends are the point — apt refuses the install if one of them
  # does not exist in this release.
  retry apt-get install -y --no-install-recommends "$deb"
  [[ "$(dpkg-query -W -f='${Status}' kanshi-gui)" == "install ok installed" ]] || fail "dpkg does not report kanshi-gui as installed"

  check_tree "" /usr /usr/lib/systemd/user
  check_not_enabled /etc/systemd /usr/lib/systemd /root/.config/systemd
  check_runs /usr gtk

  apt-get remove -y kanshi-gui
  check_gone "" /usr /usr/lib/systemd/user
}

# ── rpm ────────────────────────────────────────────────────────────────────
mode_rpm() {
  local manager="$1" rpm
  rpm="$(one_file "$DIST"/kanshi-gui-*."$UNAME_ARCH".rpm)"
  rpm -qpi "$rpm"
  rpm -qp --requires "$rpm"

  # Weak dependencies off, for the same reason as --no-install-recommends
  # above. The hard requirements — kanshi by name, every library by soname —
  # have to resolve on this distribution or the install fails.
  case "$manager" in
    dnf)
      retry dnf install -y --setopt=install_weak_deps=False "$rpm"
      ;;
    zypper)
      retry zypper --non-interactive refresh
      retry zypper --non-interactive install --allow-unsigned-rpm --no-recommends "$rpm"
      ;;
  esac
  rpm -q kanshi-gui || fail "rpm does not report kanshi-gui as installed"
  # Sizes, digests and modes of the installed files against the header.
  rpm -V kanshi-gui || fail "rpm -V reports differences right after installing"
  [[ -f /usr/share/licenses/kanshi-gui/LICENSE ]] || fail "license file missing"

  check_tree "" /usr /usr/lib/systemd/user
  check_not_enabled /etc/systemd /usr/lib/systemd /root/.config/systemd
  check_runs /usr gtk

  case "$manager" in
    dnf) dnf remove -y kanshi-gui ;;
    zypper) zypper --non-interactive remove kanshi-gui ;;
  esac
  check_gone "" /usr /usr/lib/systemd/user
  [[ ! -e /usr/share/licenses/kanshi-gui ]] || fail "left behind after removal: /usr/share/licenses/kanshi-gui"
}

# ── AppImage ───────────────────────────────────────────────────────────────
mode_appimage() {
  local src appimage work home out rel helper
  src="$(one_file "$DIST"/kanshi-gui-*-"$UNAME_ARCH".AppImage)"
  work="$(mktemp -d)"
  # A copy: the artifact directory may be mounted read-only, and --appimage-
  # extract unpacks into the current directory.
  appimage="$work/$(basename "$src")"
  cp "$src" "$appimage"
  chmod 755 "$appimage"

  (cd "$work" && "$appimage" --appimage-extract >/dev/null) || fail "--appimage-extract failed"
  local appdir="$work/squashfs-root"
  [[ -x "$appdir/AppRun" ]] || fail "AppRun missing or not executable"
  [[ -f "$appdir/kanshi_gui.desktop" ]] || fail "top-level desktop file missing"
  grep -qx 'Exec=kanshi_gui' "$appdir/kanshi_gui.desktop" || fail "desktop file does not say Exec=kanshi_gui"
  [[ -f "$appdir/kanshi_gui.png" && -e "$appdir/.DirIcon" ]] || fail "icon or .DirIcon missing"
  for rel in usr/lib/kanshi_gui/kanshi_gui usr/lib/kanshi_gui/kanshi-gui-workspaced \
    usr/lib/kanshi_gui/lib/libflutter_linux_gtk.so usr/lib/kanshi_gui/lib/libapp.so \
    usr/lib/kanshi_gui/data/icudtl.dat usr/bin/kanshi-gui-mirror "usr/lib/systemd/user/$UNIT"; do
    [[ -f "$appdir/$rel" ]] || fail "missing in the AppImage: $rel"
  done
  # The /usr/bin wrappers exec a path on the HOST; they must not be in here.
  [[ ! -e "$appdir/usr/bin/kanshi_gui" && ! -e "$appdir/usr/bin/kanshi-gui-workspaced" ]] ||
    fail "the AppImage ships a launcher that execs /usr/lib/kanshi_gui on the host"
  ok "AppImage contents"

  # From here on the image itself is run, the way a user does — without
  # FUSE, which a container does not have.
  export APPIMAGE_EXTRACT_AND_RUN=1
  home="$work/home"
  mkdir -p "$home"
  run_app() { env -u XDG_BIN_HOME -u XDG_DATA_HOME -u XDG_CONFIG_HOME HOME="$home" "$appimage" "$@"; }

  out="$(run_app --help)" || fail "--help exited non-zero"
  grep -q -- '--install-helpers' <<<"$out" || fail "--help does not mention --install-helpers"
  out="$(run_app --helper-version)"
  grep -q 'helpers: not installed' <<<"$out" || fail "--helper-version before installing says: $out"
  [[ -z "$(find "$home" -mindepth 1)" ]] || fail "--help / --helper-version wrote into HOME"

  run_app --install-helpers
  helper="$home/.local/bin/kanshi-gui-workspaced"
  [[ -x "$helper" && -x "$home/.local/bin/kanshi-gui-mirror" ]] || fail "helpers not installed into ~/.local/bin"
  local unit="$home/.local/share/systemd/user/$UNIT"
  [[ -f "$unit" ]] || fail "unit not installed into ~/.local/share/systemd/user"
  grep -qxF "ExecStart=$helper" "$unit" || fail "unit: ExecStart was not rewritten to $helper"
  grep -qxF "ConditionPathExists=$helper" "$unit" || fail "unit: ConditionPathExists was not rewritten to $helper"
  ! grep -q '/usr/lib/kanshi_gui' <<<"$(grep -v '^[[:space:]]*#' "$unit")" || fail "unit still points at /usr/lib/kanshi_gui"
  [[ -z "$(find "$home" -path '*.wants/*')" ]] || fail "--install-helpers enabled the unit"
  # sha256sum rather than cmp: the Fedora image has no diffutils.
  [[ "$(sha256sum <"$helper")" == "$(sha256sum <"$appdir/usr/lib/kanshi_gui/kanshi-gui-workspaced")" ]] ||
    fail "installed helper differs from the bundled one"
  out="$("$helper" --help)"
  grep -q '^kanshi-gui-workspaced' <<<"$out" || fail "installed helper does not run: $out"
  out="$(run_app --helper-version)"
  grep -q 'same as in this AppImage' <<<"$out" || fail "--helper-version after installing says: $out"
  ok "--install-helpers"

  # Idempotent, and it notices helpers from another version.
  run_app --install-helpers >/dev/null
  echo "stale" >"$home/.local/bin/kanshi-gui-mirror"
  out="$(run_app --helper-version)"
  grep -q 'from another version' <<<"$out" || fail "--helper-version does not notice a changed helper: $out"

  run_app --remove-helpers
  [[ -z "$(find "$home" ! -type d)" ]] || fail "--remove-helpers left files behind: $(find "$home" ! -type d)"
  ok "--remove-helpers"

  # XDG overrides are honoured, and a path systemd would misread is refused
  # before anything is written.
  env HOME="$home" XDG_BIN_HOME="$work/xdg/bin" XDG_DATA_HOME="$work/xdg/data" "$appimage" --install-helpers >/dev/null
  [[ -x "$work/xdg/bin/kanshi-gui-workspaced" ]] || fail "XDG_BIN_HOME not honoured"
  grep -qxF "ExecStart=$work/xdg/bin/kanshi-gui-workspaced" "$work/xdg/data/systemd/user/$UNIT" || fail "XDG_DATA_HOME not honoured"
  env HOME="$home" XDG_BIN_HOME="$work/xdg/bin" XDG_DATA_HOME="$work/xdg/data" "$appimage" --remove-helpers >/dev/null
  [[ -z "$(find "$work/xdg" ! -type d)" ]] || fail "--remove-helpers with XDG overrides left files behind"
  mkdir -p "$work/bad home"
  if env -u XDG_BIN_HOME -u XDG_DATA_HOME HOME="$work/bad home" "$appimage" --install-helpers >/dev/null 2>&1; then
    fail "--install-helpers accepted a HOME with a space in it"
  fi
  [[ -z "$(find "$work/bad home" -mindepth 1)" ]] || fail "a refused --install-helpers still wrote files"
  ok "XDG overrides and unsafe paths"

  rm -rf "$work"
}

# ── tarball ────────────────────────────────────────────────────────────────
mode_tarball() {
  local tarball work top dest prefix home out f
  tarball="$(one_file "$DIST"/kanshi-gui-*-linux-"$UNAME_ARCH".tar.gz)"
  work="$(mktemp -d)"
  tar -xzf "$tarball" -C "$work"
  top="$(one_file "$work"/kanshi-gui-*)"
  for f in install.sh uninstall.sh README LICENSE; do
    [[ -f "$top/$f" ]] || fail "tarball: $f missing"
  done
  [[ -x "$top/install.sh" && -x "$top/uninstall.sh" ]] || fail "tarball: scripts are not executable"

  # DESTDIR, with the default-style prefix and with one in a home directory.
  # The unit directory differs: systemd reads <prefix>/lib/systemd/user only
  # below /usr and /usr/local, and $XDG_DATA_HOME/systemd/user in a home.
  home="$work/home/tester"
  mkdir -p "$home"
  local unitdir
  for prefix in /usr/local "$home/.local"; do
    unitdir="$prefix/lib/systemd/user"
    [[ "$prefix" == "$home/.local" ]] && unitdir="$prefix/share/systemd/user"
    dest="$work/dest"
    rm -rf "$dest"
    (cd "$top" && env -u XDG_DATA_HOME -u UNITDIR HOME="$home" DESTDIR="$dest" PREFIX="$prefix" ./install.sh)
    check_tree "$dest" "$prefix" "$unitdir"
    check_not_enabled "$dest" "$home"
    # Uninstalled with a DIFFERENT HOME, as through sudo: the unit has to go
    # even though this run would have picked the other directory for it.
    (cd "$top" && env -u XDG_DATA_HOME -u UNITDIR HOME=/root DESTDIR="$dest" PREFIX="$prefix" ./uninstall.sh)
    check_gone "$dest" "$prefix" "$unitdir"
    # Directories other software shares are left in place; files are not.
    [[ -z "$(find "$dest" ! -type d)" ]] || fail "uninstall.sh left files behind: $(find "$dest" ! -type d)"
  done

  # UNITDIR overrides the choice either way.
  dest="$work/dest"
  rm -rf "$dest"
  (cd "$top" && HOME="$home" DESTDIR="$dest" PREFIX=/opt/kg UNITDIR=/etc/systemd/user ./install.sh >/dev/null)
  check_tree "$dest" /opt/kg /etc/systemd/user
  (cd "$top" && HOME="$home" DESTDIR="$dest" PREFIX=/opt/kg UNITDIR=/etc/systemd/user ./uninstall.sh >/dev/null)
  [[ -z "$(find "$dest" ! -type d)" ]] || fail "uninstall.sh with UNITDIR left files behind: $(find "$dest" ! -type d)"

  # An incomplete tree is refused before the first file is written.
  cp -R "$top" "$work/broken"
  rm "$work/broken/usr/lib/kanshi_gui/lib/libapp.so"
  dest="$work/dest-broken"
  if out="$(cd "$work/broken" && DESTDIR="$dest" PREFIX=/usr/local ./install.sh 2>&1)"; then
    fail "install.sh accepted a tree without libapp.so"
  fi
  grep -q 'incomplete' <<<"$out" || fail "install.sh did not say the tree is incomplete: $out"
  [[ ! -e "$dest" ]] || fail "install.sh wrote files from an incomplete tree"
  ok "install.sh refuses an incomplete tree"

  # A prefix that cannot be written into a unit file is refused too.
  if (cd "$top" && DESTDIR="$dest" PREFIX="/opt/kanshi gui" ./install.sh >/dev/null 2>&1); then
    fail "install.sh accepted a PREFIX with a space in it"
  fi
  if (cd "$top" && DESTDIR="$dest" PREFIX="relative/path" ./install.sh >/dev/null 2>&1); then
    fail "install.sh accepted a relative PREFIX"
  fi
  [[ ! -e "$dest" ]] || fail "install.sh wrote files for a refused PREFIX"
  ok "install.sh refuses an unusable PREFIX"

  # A real install, no DESTDIR: the launchers now point at files that exist,
  # so the helper can be started through them.
  prefix="$work/opt/kanshi-gui"
  (cd "$top" && env -u XDG_DATA_HOME -u UNITDIR HOME="$home" PREFIX="$prefix" ./install.sh)
  check_tree "" "$prefix" "$prefix/lib/systemd/user"
  check_runs "$prefix"
  # A second run over an existing installation is an upgrade and must work.
  (cd "$top" && HOME="$home" PREFIX="$prefix" ./install.sh >/dev/null)
  check_tree "" "$prefix" "$prefix/lib/systemd/user"
  (cd "$top" && HOME="$home" PREFIX="$prefix" ./uninstall.sh)
  check_gone "" "$prefix" "$prefix/lib/systemd/user"
  [[ -z "$(find "$prefix" ! -type d)" ]] || fail "uninstall.sh left files behind: $(find "$prefix" ! -type d)"

  rm -rf "$work"
}

# ── installed ──────────────────────────────────────────────────────────────
mode_installed() {
  check_tree "" /usr /usr/lib/systemd/user
  check_not_enabled /etc/systemd /usr/lib/systemd
  check_runs /usr gtk
}

case "$MODE" in
  static) mode_static ;;
  installed) mode_installed ;;
  deb) mode_deb ;;
  rpm-dnf) mode_rpm dnf ;;
  rpm-zypper) mode_rpm zypper ;;
  appimage) mode_appimage ;;
  tarball) mode_tarball ;;
  *)
    usage >&2
    exit 2
    ;;
esac
echo "smoke test '$MODE' passed"
