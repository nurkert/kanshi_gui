#!/usr/bin/env bash
# make_pkgbuild.sh — fill in packaging/aur/kanshi-gui-bin/PKGBUILD.in.
#
#   scripts/make_pkgbuild.sh DIST_DIR [--allow-missing-arch] > PKGBUILD
#
# DIST_DIR holds the release tarballs and their SHA256SUMS, the way the
# release job has them after merging both architectures. The checksums are
# taken from SHA256SUMS rather than computed again, so the PKGBUILD carries
# the very sums that were written on the build machines and verified since.
#
# --allow-missing-arch writes SKIP for an architecture whose tarball is not
# there. That is for ci.yml, which builds amd64 only and still has to notice
# when this script breaks; the release job never passes it.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

die() {
  echo "make_pkgbuild.sh: $*" >&2
  exit 1
}

DIST=""
ALLOW_MISSING=0
for arg in "$@"; do
  case "$arg" in
    --allow-missing-arch) ALLOW_MISSING=1 ;;
    -*) die "unknown option: $arg" ;;
    *) DIST="$arg" ;;
  esac
done
[[ -n "$DIST" && -f "$DIST/SHA256SUMS" ]] || die "usage: make_pkgbuild.sh DIST_DIR [--allow-missing-arch]   (DIST_DIR must contain SHA256SUMS)"

VERSION_FULL="$(sed -n 's/^version:[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$ROOT_DIR/pubspec.yaml" | head -n 1)"
[[ "$VERSION_FULL" =~ ^[0-9]+(\.[0-9]+)*\+[0-9]+$ ]] || die "pubspec.yaml version '$VERSION_FULL' is not of the form 1.2.3+45."
VERSION="${VERSION_FULL%%+*}"
BUILD_NUMBER="${VERSION_FULL##*+}"

sum_for() {
  local arch="$1" name sum
  name="kanshi-gui-${VERSION}-linux-${arch}.tar.gz"
  sum="$(awk -v want="$name" '$2 == want {print $1}' "$DIST/SHA256SUMS")"
  if [[ -z "$sum" ]]; then
    [[ $ALLOW_MISSING -eq 1 ]] || die "$name is not listed in $DIST/SHA256SUMS."
    sum="SKIP"
  elif [[ ! "$sum" =~ ^[0-9a-f]{64}$ ]]; then
    die "SHA256SUMS has no usable sum for $name (got '$sum')."
  fi
  echo "$sum"
}
SUM_X86_64="$(sum_for x86_64)"
SUM_AARCH64="$(sum_for aarch64)"

while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line//@VERSION@/$VERSION}"
  line="${line//@BUILD@/$BUILD_NUMBER}"
  line="${line//@SHA256_X86_64@/$SUM_X86_64}"
  line="${line//@SHA256_AARCH64@/$SUM_AARCH64}"
  printf '%s\n' "$line"
done <"$ROOT_DIR/packaging/aur/kanshi-gui-bin/PKGBUILD.in"
