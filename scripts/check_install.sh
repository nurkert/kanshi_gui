#!/usr/bin/env bash
# check_install.sh — tests install.sh, the one-command installer served at
# https://nurkert.github.io/kanshi_gui/install.
#
#   scripts/check_install.sh                    offline: syntax, lint, and the
#                                               script against a made-up
#                                               release and made-up systems
#   scripts/check_install.sh --container IMAGE  the real thing in a container:
#                                               install the newest release,
#                                               look, uninstall, look again
#
# Offline, nothing is downloaded and nothing outside a temporary directory is
# written: the release is a directory read through file://, the distribution
# an os-release file, and apt-get, dnf, zypper and makepkg are stand-ins that
# only have to exist. The container mode needs docker and the network.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/install.sh"
fails=0

ok() { printf '  ok    %s\n' "$1"; }
bad() {
  printf '  FAIL  %s\n' "$1"
  fails=$((fails + 1))
}

# expect <name> <text> <needle>: the text has the needle.
expect() {
  if grep -qF -- "$3" <<<"$2"; then ok "$1"; else
    bad "$1 (missing: $3)"
    head -n 30 <<<"$2" | while IFS= read -r line; do printf '        | %s\n' "$line"; done
  fi
}

container() {
  local image=$1 setup user=0
  command -v docker >/dev/null 2>&1 || { echo "needs docker" >&2; exit 2; }
  case $image in
    debian* | ubuntu*) setup='apt-get update -qq && apt-get install -y -qq --no-install-recommends curl ca-certificates >/dev/null' ;;
    fedora*) setup='true' ;;
    opensuse*) setup='zypper --non-interactive --quiet install curl tar gzip >/dev/null' ;;
    archlinux*)
      # makepkg refuses root, so the script runs as a user who may sudo.
      setup='pacman -Syu --noconfirm --needed base-devel curl >/dev/null && useradd -m tester && echo "tester ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/tester'
      user=1
      ;;
    *) setup='true' ;;
  esac
  local as=''
  [ "$user" = 1 ] && as='sudo -u tester'
  echo "== install.sh in $image${CHECK_METHOD:+ (--method $CHECK_METHOD)}"
  docker run --rm -i -v "$SCRIPT:/install.sh:ro" -e CHECK_METHOD="${CHECK_METHOD:-}" "$image" sh -euc "
    $setup
    cd /tmp
    args='--yes'
    [ -z \"\$CHECK_METHOD\" ] || args=\"\$args --method \$CHECK_METHOD\"
    $as sh /install.sh \$args
    export PATH=\"\$PATH:/usr/local/bin\"
    command -v kanshi_gui >/dev/null || { echo 'kanshi_gui is not on the PATH after installing' >&2; exit 1; }
    command -v kanshi-gui-workspaced >/dev/null || { echo 'the helper is not on the PATH after installing' >&2; exit 1; }
    kanshi-gui-workspaced --help >/dev/null 2>&1 || kanshi-gui-workspaced --version >/dev/null 2>&1 || { echo 'the helper does not start' >&2; exit 1; }
    echo '-- installed; a second run must also work'
    $as sh /install.sh \$args >/dev/null
    $as sh /install.sh --uninstall --yes
    hash -r
    if command -v kanshi_gui >/dev/null; then echo 'kanshi_gui is still there after --uninstall' >&2; exit 1; fi
    echo '-- installed, started the helper, uninstalled: fine'
  "
}

if [ "${1:-}" = --container ]; then
  [ $# -eq 2 ] || { echo "usage: check_install.sh --container IMAGE" >&2; exit 2; }
  container "$2"
  exit 0
fi

echo "== syntax and lint"
if sh -n "$SCRIPT"; then ok "sh -n"; else bad "sh -n"; fi
if command -v dash >/dev/null 2>&1; then
  if dash -n "$SCRIPT"; then ok "dash -n"; else bad "dash -n"; fi
fi
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck "$SCRIPT" "${BASH_SOURCE[0]}"; then ok "shellcheck"; else bad "shellcheck"; fi
else
  echo "  skip  shellcheck (not installed)"
fi
# Piped into sh, a script that is cut off must not have run anything: all of
# it is functions, and the one call is the last line.
if [ "$(tail -n 1 "$SCRIPT")" = 'main "$@"' ]; then ok "the last line is the only call"; else bad "the last line is the only call"; fi

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# A made-up release 9.9.9+1: an archive with an installer that writes one
# file, and empty files for the other formats.
V=9.9.9+1
REL="$T/releases/download/v$V"
mkdir -p "$REL" "$T/src/kanshi-gui-9.9.9" "$T/bin"
cat >"$T/src/kanshi-gui-9.9.9/install.sh" <<'EOF'
#!/bin/sh
set -eu
case ${1:-} in
  --uninstall) rm -rf "$PREFIX/lib/kanshi_gui" "$PREFIX/bin/kanshi_gui" ;;
  *) mkdir -p "$PREFIX/lib/kanshi_gui" "$PREFIX/bin" && echo fake >"$PREFIX/bin/kanshi_gui" ;;
esac
EOF
tar -czf "$REL/kanshi-gui-9.9.9-linux-x86_64.tar.gz" -C "$T/src" kanshi-gui-9.9.9
tar -czf "$REL/kanshi-gui-9.9.9-linux-aarch64.tar.gz" -C "$T/src" kanshi-gui-9.9.9
for f in kanshi-gui_9.9.9+1_amd64.deb kanshi-gui_9.9.9+1_arm64.deb \
  kanshi-gui-9.9.9-1.x86_64.rpm kanshi-gui-9.9.9-1.aarch64.rpm PKGBUILD; do
  echo "$f" >"$REL/$f"
done
(cd "$REL" && sha256sum -- * >SHA256SUMS)

for tool in apt-get dnf zypper makepkg; do
  printf '#!/bin/sh\nexit 0\n' >"$T/bin/$tool"
  chmod +x "$T/bin/$tool"
done

# plan <os-release text> <arch> <tools on the PATH> [options…]: a dry run.
plan() {
  local osr=$1 arch=$2 tools=$3
  shift 3
  rm -rf "$T/path" && mkdir "$T/path"
  for tool in $tools; do ln -s "$T/bin/$tool" "$T/path/$tool"; done
  printf '%s\n' "$osr" >"$T/os-release"
  env PATH="$T/path:$PATH" HOME="$T/home" \
    KANSHI_GUI_RELEASES_URL="file://$T/releases" KANSHI_GUI_OS_RELEASE="$T/os-release" \
    KANSHI_GUI_ARCH="$arch" sh "$SCRIPT" --dry-run --version "$V" "$@" 2>&1 || true
}

echo "== which system gets what"
out=$(plan $'ID=debian\nPRETTY_NAME="Debian 13"' x86_64 apt-get)
expect "Debian: apt" "$out" "Method:  .deb with apt-get"
expect "Debian: the amd64 .deb" "$out" "kanshi-gui_9.9.9+1_amd64.deb"
expect "Debian: the key is checked" "$out" "KEY.gpg, check its SHA-256"
out=$(plan $'ID=linuxmint\nID_LIKE="ubuntu debian"' aarch64 apt-get)
expect "Mint on aarch64: the arm64 .deb" "$out" "kanshi-gui_9.9.9+1_arm64.deb"
out=$(plan $'ID=fedora\nPRETTY_NAME="Fedora 43"' x86_64 dnf)
expect "Fedora: dnf" "$out" "dnf install -y"
expect "Fedora: the x86_64 .rpm" "$out" "kanshi-gui-9.9.9-1.x86_64.rpm"
out=$(plan $'ID=opensuse-tumbleweed\nID_LIKE="opensuse suse"' aarch64 zypper)
expect "openSUSE: zypper" "$out" "zypper --non-interactive install --allow-unsigned-rpm"
expect "openSUSE on aarch64: the aarch64 .rpm" "$out" "kanshi-gui-9.9.9-1.aarch64.rpm"
if [ "$(id -u)" != 0 ]; then
  out=$(plan $'ID=arch\nPRETTY_NAME="Arch Linux"' x86_64 makepkg)
  expect "Arch: makepkg" "$out" "makepkg --syncdeps --install"
fi
out=$(plan $'ID=arch' x86_64 "")
expect "Arch without makepkg: the archive" "$out" "Method:  archive to $T/home/.local"
out=$(plan $'ID=void\nPRETTY_NAME="Void Linux"' x86_64 "")
expect "Void: the archive" "$out" "kanshi-gui-9.9.9-linux-x86_64.tar.gz"
expect "Void: says why" "$out" "no package for Void Linux"
out=$(plan $'ID=debian' x86_64 apt-get --method tarball --prefix /opt/kg)
expect "--method and --prefix are honoured" "$out" "PREFIX=/opt/kg sh"
out=$(plan $'ID=nixos' x86_64 "")
expect "NixOS: refused" "$out" "Nothing was changed."
out=$(plan $'ID=debian' riscv64 apt-get)
expect "riscv64: refused" "$out" "not riscv64"
out=$(plan $'ID=debian' x86_64 apt-get --prefix /opt/kg)
expect "--prefix without the archive: refused" "$out" "--prefix applies to the archive method"
expect "a dry run says so" "$(plan $'ID=void' x86_64 "")" "Dry run: nothing was changed."

echo "== the archive method, for real, into a temporary prefix"
real() {
  env HOME="$T/home" KANSHI_GUI_RELEASES_URL="file://$T/releases" \
    KANSHI_GUI_OS_RELEASE="$T/os-release" KANSHI_GUI_ARCH=x86_64 \
    sh "$SCRIPT" --yes --version "$V" --method tarball --prefix "$T/prefix" 2>&1 || true
}
printf 'ID=void\n' >"$T/os-release"
out=$(real)
expect "installs" "$out" "kanshi_gui $V is installed"
if [ -f "$T/prefix/bin/kanshi_gui" ]; then ok "the archive's installer ran for the prefix"; else bad "the archive's installer ran for the prefix"; fi
# With a prefix, --uninstall means the archive there, even on a machine where
# the package is installed too. The stand-in says "installed" to everything.
printf '#!/bin/sh\necho "install ok installed"\n' >"$T/bin/dpkg-query"
chmod +x "$T/bin/dpkg-query"
rm -rf "$T/path" && mkdir "$T/path" && ln -s "$T/bin/dpkg-query" "$T/path/dpkg-query"
out=$(env PATH="$T/path:$PATH" HOME="$T/home" KANSHI_GUI_RELEASES_URL="file://$T/releases" KANSHI_GUI_OS_RELEASE="$T/os-release" \
  sh "$SCRIPT" --yes --version "$V" --prefix "$T/prefix" --uninstall 2>&1 || true)
expect "--uninstall --prefix leaves a package alone" "$out" "an archive installation in $T/prefix"
expect "uninstalls" "$out" "kanshi_gui is removed"
if [ ! -e "$T/prefix/bin/kanshi_gui" ]; then ok "the files are gone"; else bad "the files are gone"; fi

echo "== a download that is not what SHA256SUMS says"
echo tampered >>"$REL/kanshi-gui-9.9.9-linux-x86_64.tar.gz"
out=$(real)
expect "is refused" "$out" "checksum mismatch"
if [ ! -e "$T/prefix/bin/kanshi_gui" ]; then ok "and nothing is installed"; else bad "and nothing is installed"; fi

echo "== no terminal and no --yes"
out=$(env HOME="$T/home" KANSHI_GUI_RELEASES_URL="file://$T/releases" KANSHI_GUI_OS_RELEASE="$T/os-release" \
  setsid sh "$SCRIPT" --version "$V" --method tarball --prefix "$T/prefix" </dev/null 2>&1 || true)
expect "stops before anything" "$out" "no terminal to ask on"

echo
if [ "$fails" -eq 0 ]; then echo "install.sh: all checks passed"; else
  echo "install.sh: $fails check(s) failed"
  exit 1
fi
