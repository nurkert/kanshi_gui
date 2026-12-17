#!/bin/sh
# install.sh — install kanshi_gui from this directory, or remove it again.
#
#   sudo ./install.sh                      into /usr/local
#   PREFIX="$HOME/.local" ./install.sh     into your home directory, no root
#   DESTDIR=/tmp/pkg PREFIX=/usr ./install.sh    for packagers
#   ./install.sh --uninstall               what uninstall.sh runs
#
# Installing and uninstalling live in ONE file on purpose: both work from the
# same list of paths, so there is no second list that can forget a file the
# first one installed. `make install` and `make uninstall` in the source tree
# run this script too.
#
# POSIX sh. It runs on whatever /bin/sh the target distribution has.
set -eu

APP=kanshi_gui
UNIT=kanshi-gui-workspaces.service

# Everything outside the bundle directory, relative to the prefix. The bundle
# (lib/kanshi_gui) is handled as a directory: it is entirely ours.
FILES="bin/kanshi_gui
bin/kanshi-gui-workspaced
bin/kanshi-gui-mirror
share/applications/kanshi_gui.desktop
share/pixmaps/kanshi_gui.png
share/icons/hicolor/512x512/apps/kanshi_gui.png"
BUNDLE=lib/kanshi_gui
# What has to be in the bundle for the app to start at all.
BUNDLE_FILES="kanshi_gui
kanshi-gui-workspaced
lib/libflutter_linux_gtk.so
lib/libapp.so
data/icudtl.dat"

die() {
  echo "install.sh: $*" >&2
  exit 1
}

usage() {
  cat <<EOF
Usage: [PREFIX=/usr/local] [DESTDIR=] ./install.sh [--uninstall]

  PREFIX    where to install (default /usr/local); must be an absolute path
  DESTDIR   staging root put in front of PREFIX, for building packages
  UNITDIR   where the systemd user unit goes. Default: PREFIX/lib/systemd/user,
            or PREFIX/share/systemd/user when PREFIX is your ~/.local

Uninstalling needs the same PREFIX (and UNITDIR) the installation was given.
EOF
}

mode=install
for arg in "$@"; do
  case $arg in
    --uninstall) mode=uninstall ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die "unknown argument '$arg' (see --help)" ;;
  esac
done

PREFIX=${PREFIX:-/usr/local}
DESTDIR=${DESTDIR:-}
# "/usr/local/" and "/usr/local" are the same place; written into a unit file
# they would not look like it.
while :; do
  case $PREFIX in
    */) PREFIX=${PREFIX%/} ;;
    *) break ;;
  esac
done

# PREFIX is written INTO files: two shell scripts, a desktop entry and a
# systemd unit, each with its own idea of quoting, and it passes through sed
# on the way. A space, a quote, a `%` or a `$` would each need escaping in up
# to four different ways — and a unit that systemd reads differently from
# what was meant fails at the next login, nowhere near this script. So those
# characters are refused, with a message, here.
check_path() {
  case $1 in
    /?*) ;;
    *) die "$2 must be an absolute path, not '$1'." ;;
  esac
  case $1 in
    *[[:space:]\"\'\\\$\`%\&\|\;\<\>\(\)\*\?\[\]\{\}\#\!]*)
      die "$2 ('$1') contains whitespace or a character that cannot be written safely into a desktop entry and a systemd unit. Choose a plain path."
      ;;
  esac
}
check_path "$PREFIX" PREFIX

# systemd reads user units from <prefix>/lib/systemd/user for exactly two
# prefixes, /usr and /usr/local. A unit in ~/.local/lib/systemd/user is a
# file nothing ever looks at. What systemd does read in a home directory is
# $XDG_DATA_HOME/systemd/user — its documented place for "units of packages
# installed in the home directory" — and for PREFIX=~/.local that is
# PREFIX/share/systemd/user. So that one prefix gets the directory that
# works instead of the one that merely looks consistent.
unitdir_lib=$PREFIX/lib/systemd/user
unitdir_share=$PREFIX/share/systemd/user
if [ -z "${UNITDIR:-}" ]; then
  UNITDIR=$unitdir_lib
  if [ -n "${HOME:-}" ] && [ "$PREFIX/share" = "${XDG_DATA_HOME:-$HOME/.local/share}" ]; then
    UNITDIR=$unitdir_share
  fi
fi
check_path "$UNITDIR" UNITDIR

root=$DESTDIR$PREFIX
unit_dest=$DESTDIR$UNITDIR/$UNIT

# Only on the live system; under DESTDIR the package manager that picks the
# tree up does it. Never fatal: a missing or grumpy cache tool must not turn
# a finished installation into a failure.
#
# Only a cache that ALREADY exists is refreshed. Creating one would leave a
# file behind in a prefix that never had it — an icon-theme.cache in
# ~/.local/share/icons/hicolor that uninstalling does not remove. Without a
# cache GTK reads the directory itself, and a new mtime on it is all it
# needs to look again.
#
# update-desktop-database is not called at all: it indexes MimeType= lines,
# and this app's desktop entry has none. Menus read the entry directly.
refresh_caches() {
  [ -z "$DESTDIR" ] || return 0
  icons=$PREFIX/share/icons/hicolor
  [ -d "$icons" ] || return 0
  if [ -f "$icons/icon-theme.cache" ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
    # -t: /usr/local and ~/.local have no index.theme of their own.
    gtk-update-icon-cache -q -t -f "$icons" >/dev/null 2>&1 || :
  else
    touch "$icons" 2>/dev/null || :
  fi
}

# Whether systemd --user reads units from this directory by itself.
unitdir_is_searched() {
  case $UNITDIR in
    /usr/lib/systemd/user | /usr/local/lib/systemd/user | /etc/systemd/user) return 0 ;;
    /usr/share/systemd/user | /usr/local/share/systemd/user) return 0 ;;
  esac
  if [ -n "${HOME:-}" ]; then
    [ "$UNITDIR" = "${XDG_DATA_HOME:-$HOME/.local/share}/systemd/user" ] && return 0
    [ "$UNITDIR" = "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" ] && return 0
  fi
  return 1
}

# Whether the unit this user's systemd has loaded is the very file about to
# be removed. The name alone is not enough: someone trying a second copy
# under /tmp/prefix next to an installed .deb would otherwise have the
# removal of the copy switch off the service of the package.
unit_is_loaded_from_here() {
  [ -z "$DESTDIR" ] && [ -f "$unit_dest" ] || return 1
  # Root cannot reach a per-user service at all.
  [ "$(id -u)" != 0 ] || return 1
  command -v systemctl >/dev/null 2>&1 || return 1
  loaded=$(systemctl --user show -p FragmentPath --value "$UNIT" 2>/dev/null) || return 1
  [ -n "$loaded" ] || return 1
  [ "$loaded" = "$unit_dest" ] && return 0
  # A unit made known with `systemctl --user link` is loaded through a
  # symlink; compare where both really are.
  command -v readlink >/dev/null 2>&1 || return 1
  [ "$(readlink -f -- "$loaded" 2>/dev/null)" = "$(readlink -f -- "$unit_dest" 2>/dev/null)" ]
}

do_uninstall() {
  # While the unit file still exists: afterwards systemd no longer knows
  # which symlinks were this unit's. Failure is ignored — it also fails when
  # the service was simply never switched on.
  if unit_is_loaded_from_here; then
    systemctl --user disable --now "$UNIT" >/dev/null 2>&1 || :
  fi

  for rel in $FILES; do
    rm -f -- "$root/$rel"
  done
  # Both places the unit can have gone by default, not only the one this
  # run would pick: which of the two it was depended on HOME, and an
  # uninstall through sudo does not see the HOME the installation saw.
  rm -f -- "$unit_dest" "$DESTDIR$unitdir_lib/$UNIT" "$DESTDIR$unitdir_share/$UNIT"
  # Built from a checked PREFIX plus a fixed suffix; this can only ever name
  # a directory called lib/kanshi_gui.
  rm -rf -- "${root:?}/$BUNDLE"

  # Directories that other software shares (bin, share/applications, …) are
  # left alone even when empty: removing /usr/local/bin because this app was
  # the last thing in it is not an uninstaller's call.
  refresh_caches
  if [ -z "$DESTDIR" ] && command -v systemctl >/dev/null 2>&1 && [ "$(id -u)" != 0 ]; then
    systemctl --user daemon-reload >/dev/null 2>&1 || :
  fi

  echo "kanshi_gui removed from $root."
  if [ -z "$DESTDIR" ] && [ "$(id -u)" = 0 ]; then
    cat <<EOF
If a user had switched the workspace helper on, root cannot reach that
switch. It no longer starts anything; what is left is one dangling link the
user can delete:  ~/.config/systemd/user/default.target.wants/$UNIT
EOF
  fi
}

do_install() {
  src=${SRCDIR:-$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)}/usr

  # Checked completely BEFORE the first file is written. A half-unpacked
  # download otherwise leaves a half-installed app: a launcher in bin/ whose
  # binary never arrived.
  missing=
  for rel in $FILES "lib/systemd/user/$UNIT"; do
    [ -f "$src/$rel" ] || missing="$missing $rel"
  done
  for rel in $BUNDLE_FILES; do
    [ -f "$src/$BUNDLE/$rel" ] || missing="$missing $BUNDLE/$rel"
  done
  [ -d "$src/$BUNDLE/data/flutter_assets" ] || missing="$missing $BUNDLE/data/flutter_assets"
  if [ -n "$missing" ]; then
    echo "install.sh: this tree is incomplete; nothing was installed. Missing under $src:" >&2
    for rel in $missing; do
      echo "  $rel" >&2
    done
    echo "Unpack the archive again, or — in a source checkout — run 'make build' first." >&2
    exit 1
  fi

  if ! mkdir -p -- "$root" 2>/dev/null || [ ! -w "$root" ]; then
    die "cannot write to $root. Run it with sudo, or install into your home directory: PREFIX=\"\$HOME/.local\" ./install.sh"
  fi

  # The bundle is replaced as a whole, so files a previous version shipped
  # and this one does not are gone afterwards.
  mkdir -p -- "$root/lib"
  rm -rf -- "${root:?}/$BUNDLE"
  cp -R -- "$src/$BUNDLE" "$root/$BUNDLE"
  chmod -R u=rwX,go=rX "$root/$BUNDLE"

  # The packaged tree says /usr everywhere. For any other prefix the four
  # text files that carry an absolute path — both launchers, the desktop
  # entry, the unit — are rewritten on the way in; the rest is copied.
  put() {
    mkdir -p -- "$(dirname -- "$2")"
    rm -f -- "$2"
    case $1 in
      */bin/$APP | */bin/kanshi-gui-workspaced | *.desktop | *.service)
        sed -e "s|/usr/lib/$APP/|$PREFIX/lib/$APP/|g" \
          -e "s|^Exec=/usr/bin/|Exec=$PREFIX/bin/|" "$1" >"$2"
        ;;
      *) cp -- "$1" "$2" ;;
    esac
    chmod "$3" "$2"
  }
  for rel in $FILES; do
    case $rel in
      bin/*) put "$src/$rel" "$root/$rel" 755 ;;
      *) put "$src/$rel" "$root/$rel" 644 ;;
    esac
  done
  put "$src/lib/systemd/user/$UNIT" "$unit_dest" 644

  # The substitution above matches text. Should one of these files ever
  # change shape it would match nothing and still succeed — so the result is
  # read back, and a path that does not point into this installation is an
  # error, not a surprise at the next login.
  helper=$PREFIX/lib/$APP/kanshi-gui-workspaced
  expect() {
    grep -qxF "$1" "$2" ||
      die "expected the line '$1' in $2 and did not find it. The installation is incomplete; run ./uninstall.sh."
  }
  expect "ExecStart=$helper" "$unit_dest"
  expect "ConditionPathExists=$helper" "$unit_dest"
  expect "Exec=$PREFIX/bin/$APP" "$root/share/applications/$APP.desktop"
  expect "exec $PREFIX/lib/$APP/$APP \"\$@\"" "$root/bin/$APP"
  expect "exec $helper \"\$@\"" "$root/bin/kanshi-gui-workspaced"

  refresh_caches
  if [ -z "$DESTDIR" ] && command -v systemctl >/dev/null 2>&1 && [ "$(id -u)" != 0 ]; then
    systemctl --user daemon-reload >/dev/null 2>&1 || :
  fi

  echo "kanshi_gui installed in $root."
  # Everything below is advice for a live system.
  [ -z "$DESTDIR" ] || return 0

  case ":${PATH:-}:" in
    *":$PREFIX/bin:"*) ;;
    *)
      cat <<EOF

Note: $PREFIX/bin is not on your PATH.
kanshi starts kanshi-gui-workspaced and kanshi-gui-mirror by name, so that
directory has to be on the PATH of the session kanshi runs in — for a session
started by a display manager that usually means ~/.profile or
~/.config/environment.d/, not ~/.bashrc.
EOF
      ;;
  esac

  # The workspace service is installed switched off, like in every other
  # package of this app. Nothing here enables it.
  if ! unitdir_is_searched; then
    cat <<EOF

Note: systemd does not look for user units in $UNITDIR.
The optional workspace service is installed there, switched off. To make it
known to systemd (this enables nothing):
  systemctl --user link $UNITDIR/$UNIT
EOF
  fi
}

case $mode in
  install) do_install ;;
  uninstall) do_uninstall ;;
esac
