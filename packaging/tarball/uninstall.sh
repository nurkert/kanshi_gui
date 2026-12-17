#!/bin/sh
# uninstall.sh — remove what install.sh installed.
#
#   sudo ./uninstall.sh
#   PREFIX="$HOME/.local" ./uninstall.sh
#
# Give it the same PREFIX (and DESTDIR / UNITDIR, if any) as the installation.
# The work is done by install.sh, which holds the one list of installed
# paths; a second list in this file would sooner or later miss a file.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
exec sh "$here/install.sh" --uninstall "$@"
