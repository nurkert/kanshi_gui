#!/usr/bin/env bash
# ci_install_build_deps.sh — everything the Debian build container needs to
# build the app and cut all four package formats.
#
# One script for release.yml and ci.yml, so the packaging job that runs on
# every push installs exactly what the release job will install on a tag. Two
# lists in two workflow files would drift, and the place where a missing
# package shows up first has to be a branch push — a tag that fails burns its
# version number.
#
# Runs as root inside debian:bullseye-slim, after the workflow's bootstrap
# step has switched apt to snapshot.debian.org (see release.yml for why).
set -euo pipefail

packages=(
  # Flutter's Linux desktop toolchain.
  clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-10-dev
  # .deb — and binutils for readelf, which reads the rpm's library
  # requirements out of the binaries.
  dpkg-dev binutils
  # .rpm: on Debian, rpmbuild is part of the package called rpm.
  rpm
  # AppImage: appimagetool refuses to run without file(1) ("file command is
  # missing but required").
  file
)

# Retried, because a Debian mirror hiccup here is one of the things that has
# already cost a release (2.1.5+49).
for attempt in 1 2 3; do
  apt-get install -y --no-install-recommends "${packages[@]}" && exit 0
  echo "attempt $attempt failed, retrying in 15s" >&2
  apt-get update || true
  sleep 15
done
exit 1
