#!/bin/sh
# kanshi_gui installer for Linux (x86_64 and aarch64).
#
#   curl -fsSL https://nurkert.github.io/kanshi_gui/install | sh
#
# Read it first, then run it. Options go after `sh -s --`:
#
#   curl -fsSL https://nurkert.github.io/kanshi_gui/install | sh -s -- --dry-run
#
# What it does, by system:
#   Debian, Ubuntu and derivatives  installs the .deb of the release with
#       apt-get and adds the APT repository apt.nurkert.de (key to
#       /usr/share/keyrings/, source to /etc/apt/sources.list.d/), so later
#       versions come with apt upgrade. The repository's key is checked
#       against the SHA-256 pinned in this script before it is used. If the
#       repository cannot be reached, the .deb is installed without it.
#   Fedora and relatives  installs the .rpm of the release with dnf.
#   openSUSE  installs the .rpm of the release with zypper.
#   Arch and relatives  builds the package kanshi-gui-bin from the release's
#       PKGBUILD with makepkg and installs it with pacman, if makepkg is
#       there and this is not root; otherwise the archive.
#   Any other Linux with glibc  unpacks the release archive (.tar.gz) and
#       runs the installer inside it for ~/.local, without root (as root:
#       /usr/local).
#   Anything else (musl, other architectures, not Linux): a message, nothing
#       is changed.
#
# It runs as your user and calls sudo only for the package step, printing
# the command first, and only after every file is downloaded and checked.
# Before it changes anything it shows every step and asks; without a
# terminal it stops unless --yes is given. Running it again installs the
# newest release over the one that is there.
#
# Options:
#   --yes, -y        answer every question with yes
#   --dry-run        show what would happen, change nothing
#   --version X      install this release (e.g. 2.5.0+64) instead of the newest
#   --method M       apt, rpm, pkgbuild or tarball instead of the detected one
#   --prefix DIR     target of the archive method (default ~/.local)
#   --uninstall      remove kanshi_gui again, however it was installed; with
#                    --prefix, the archive installation there and nothing else
#   --help, -h       this text
#
# Checksums: every file comes over HTTPS from the GitHub release and is
# checked against the release's SHA256SUMS; a missing line or a wrong sum
# stops the script before anything is installed. The releases are not
# signed, so the checksum protects against a damaged download, not against
# a tampered release.
#
# Environment, for mirrors and tests:
#   KANSHI_GUI_RELEASES_URL    releases base, default
#                              https://github.com/nurkert/kanshi_gui/releases
#                              (https:// or file://; files are read from
#                              <base>/download/v<version>/)
#   KANSHI_GUI_APT_URL         APT repository, default https://apt.nurkert.de
#   KANSHI_GUI_APT_KEY_SHA256  SHA-256 of that repository's KEY.gpg
#   KANSHI_GUI_OS_RELEASE      os-release file, default /etc/os-release
#   KANSHI_GUI_ARCH            machine name, default `uname -m`
#
# Source: https://github.com/nurkert/kanshi_gui/blob/main/install.sh
# License: GPL-3.0-or-later
#
# The whole script is a set of functions; only the last line runs anything,
# so a download cut short executes nothing. scripts/check_install.sh tests it.

set -u

SITE=https://nurkert.github.io/kanshi_gui
PACKAGE=kanshi-gui
ARCH_PACKAGE=kanshi-gui-bin

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}
# An unsupported system: say why, change nothing.
refuse() {
  printf '%s\n' "$*" "Nothing was changed." >&2
  exit 1
}

# Whether a terminal is there to ask on. The script itself usually arrives on
# stdin through a pipe, so questions go to /dev/tty, never to stdin.
have_tty() { (true </dev/tty) 2>/dev/null; }

# ask <question>: 0 for yes. --yes answers for the user and says so.
ask() {
  if [ "$opt_yes" = 1 ]; then
    say "$1 [y/N] y (--yes)"
    return 0
  fi
  printf '%s [y/N] ' "$1" >/dev/tty
  answer=
  read -r answer </dev/tty || answer=
  case $answer in
    [yY] | [yY][eE][sS]) return 0 ;;
  esac
  return 1
}

# try <command...>: in the plan only shown, otherwise shown and run, with its
# exit status. Its stdin is the terminal or nothing, never the pipe that
# carries this script.
try() {
  if [ "$phase" = plan ]; then
    printf '    %s\n' "$*"
    return 0
  fi
  printf '+ %s\n' "$*"
  if [ "$tty" = 1 ]; then
    "$@" </dev/tty
  else
    "$@" </dev/null
  fi
}

# run <command...>: like try, but a failure stops the script.
run() {
  try "$@" || die "this step failed: $*"
}

# as_root <command...>: the package step, through sudo unless already root.
as_root() {
  if [ -n "$sudo" ]; then
    run "$sudo" "$@"
  else
    run "$@"
  fi
}

unquote() {
  uq=$1
  uq=${uq#\"}
  uq=${uq%\"}
  uq=${uq#\'}
  uq=${uq%\'}
  printf '%s' "$uq"
}

# Reads ID, ID_LIKE and PRETTY_NAME without executing the file.
read_os_release() {
  distro_id=
  distro_like=
  distro_name=
  osr=${KANSHI_GUI_OS_RELEASE:-/etc/os-release}
  if [ ! -r "$osr" ] && [ -z "${KANSHI_GUI_OS_RELEASE:-}" ]; then
    osr=/usr/lib/os-release
  fi
  if [ -r "$osr" ]; then
    while IFS= read -r osr_line || [ -n "$osr_line" ]; do
      case $osr_line in
        ID=*) distro_id=$(unquote "${osr_line#ID=}") ;;
        ID_LIKE=*) distro_like=$(unquote "${osr_line#ID_LIKE=}") ;;
        PRETTY_NAME=*) distro_name=$(unquote "${osr_line#PRETTY_NAME=}") ;;
      esac
    done <"$osr"
  fi
  [ -n "$distro_name" ] || distro_name=${distro_id:-this system}
}

# The names the release files use for this machine.
detect_platform() {
  os=$(uname -s)
  [ "$os" = Linux ] || refuse "kanshi_gui is for Linux (Wayland); this is $os."
  arch=${KANSHI_GUI_ARCH:-$(uname -m)}
  case $arch in
    x86_64 | amd64) deb_arch=amd64 rpm_arch=x86_64 tar_arch=x86_64 ;;
    aarch64 | arm64) deb_arch=arm64 rpm_arch=aarch64 tar_arch=aarch64 ;;
    *) refuse "kanshi_gui is built for x86_64 and aarch64, not $arch. It can be built from source: https://github.com/nurkert/kanshi_gui#build-from-source" ;;
  esac
  read_os_release
}

# debian, fedora, suse, arch or other, from ID and then ID_LIKE.
linux_family() {
  for word in $distro_id $distro_like; do
    case $word in
      debian | ubuntu | raspbian | linuxmint | pop) echo debian && return 0 ;;
      fedora | rhel | centos | rocky | almalinux) echo fedora && return 0 ;;
      opensuse* | suse | sles | sled) echo suse && return 0 ;;
      arch | archlinux | manjaro | endeavouros | cachyos | artix) echo arch && return 0 ;;
    esac
  done
  echo other
}

usage() {
  cat <<EOF
Usage: sh install.sh [options]
   or: curl -fsSL $SITE/install | sh -s -- [options]

  --yes, -y        answer every question with yes
  --dry-run        show what would happen, change nothing
  --version X      install this release (e.g. 2.5.0+64) instead of the newest
  --method M       apt, rpm, pkgbuild or tarball instead of the detected one
  --prefix DIR     target of the archive method (default ~/.local)
  --uninstall      remove kanshi_gui again, however it was installed
  --help, -h       this text
EOF
}

parse_args() {
  opt_yes=0
  opt_dry=0
  opt_uninstall=0
  opt_version=
  opt_method=
  opt_prefix=
  while [ $# -gt 0 ]; do
    case $1 in
      --yes | -y) opt_yes=1 ;;
      --dry-run) opt_dry=1 ;;
      --uninstall) opt_uninstall=1 ;;
      --version | --method | --prefix)
        [ $# -ge 2 ] || die "$1 needs a value"
        set_option "$1" "$2"
        shift
        ;;
      --version=* | --method=* | --prefix=*) set_option "${1%%=*}" "${1#*=}" ;;
      --help | -h)
        usage
        exit 0
        ;;
      *)
        usage >&2
        die "unknown option: $1"
        ;;
    esac
    shift
  done
}

set_option() {
  case $1 in
    --version)
      opt_version=${2#v}
      valid_version "$opt_version" || die "--version takes a release like 2.5.0+64, not '$2'"
      ;;
    --method)
      case $2 in
        apt | rpm | pkgbuild | tarball) opt_method=$2 ;;
        *) die "--method takes apt, rpm, pkgbuild or tarball, not '$2'" ;;
      esac
      ;;
    --prefix)
      case $2 in
        /*) opt_prefix=${2%/} ;;
        *) die "--prefix takes an absolute path, not '$2'" ;;
      esac
      [ -n "$opt_prefix" ] || die "--prefix / is not a place to install to"
      ;;
  esac
}

# 2.5.0 or 2.5.0+64: what the tags of this project look like, without the v.
valid_version() {
  case $1 in
    '' | *[!0-9.+]* | .* | *. | *..* | *+*+* | +* | *+) return 1 ;;
    *.*.*) return 0 ;;
  esac
  return 1
}

# Only HTTPS, or file:// for a local mirror or a test.
check_url() {
  case $1 in
    https://* | file://*) ;;
    *) die "refusing $1: downloads only over HTTPS" ;;
  esac
}

# fetch <url> <file>
fetch() {
  case $1 in
    https://*)
      if command -v curl >/dev/null 2>&1; then
        curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 -o "$2" "$1"
      else
        wget --https-only -q -O "$2" "$1"
      fi
      ;;
    file://*) cp "${1#file://}" "$2" ;;
    *) die "refusing $1: downloads only over HTTPS" ;;
  esac
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sum_out=$(sha256sum <"$1") || return 1
  elif command -v shasum >/dev/null 2>&1; then
    sum_out=$(shasum -a 256 <"$1") || return 1
  elif command -v openssl >/dev/null 2>&1; then
    sum_out=$(openssl dgst -sha256 -r <"$1") || return 1
  else
    die "no tool for SHA-256 found (sha256sum, shasum or openssl)"
  fi
  printf '%s' "${sum_out%% *}"
}

# asset_like <pattern>: the one file name in SHA256SUMS that matches the shell
# pattern, with its sum in asset_sum. The release names its files after the
# version and the build number in ways that differ per format, so the names
# are read from the list rather than put together here.
asset_like() {
  asset=
  asset_sum=
  while IFS= read -r sums_line || [ -n "$sums_line" ]; do
    sums_hash=${sums_line%% *}
    sums_name=${sums_line#* }
    sums_name=${sums_name# }
    sums_name=${sums_name#\*}
    case $sums_hash in
      *[!0-9a-f]*) continue ;;
    esac
    [ ${#sums_hash} -eq 64 ] || continue
    case $sums_name in
      */* | '' | .*) continue ;;
    esac
    # shellcheck disable=SC2254 # the pattern is meant to be one
    case $sums_name in
      $1)
        [ -z "$asset" ] || die "SHA256SUMS of $version names more than one file like $1"
        asset=$sums_name
        asset_sum=$sums_hash
        ;;
    esac
  done <"$tmp/SHA256SUMS"
  [ -n "$asset" ] || die "the release $version has no file like $1. Nothing was installed."
}

# fetch_verified <pattern>: downloads the file of the release that matches,
# into $tmp/$asset, and stops unless its sum is the one SHA256SUMS names.
fetch_verified() {
  asset_like "$1"
  if [ "$phase" = plan ]; then
    printf '    %s\n' "download $base/$asset" "check it against SHA256SUMS ($asset_sum)"
    return 0
  fi
  say "Downloading $asset"
  fetch "$base/$asset" "$tmp/$asset" || die "could not download $base/$asset"
  fv_have=$(sha256_of "$tmp/$asset") || die "could not compute the checksum of $asset"
  if [ "$fv_have" != "$asset_sum" ]; then
    rm -f "$tmp/$asset"
    die "checksum mismatch for $asset: SHA256SUMS says $asset_sum, the download has $fv_have. Nothing was installed."
  fi
  say "Checksum matches SHA256SUMS: $asset"
}

# dearmor <KEY.gpg> <keyring>: the base64 body of an armored OpenPGP key,
# decoded, which is what `gpg --dearmor` writes and what apt's signed-by reads
# from a .gpg file. Only the encoding changes; the input has been checked
# against the pinned SHA-256 before. No gnupg needed.
dearmor() {
  tr -d '\r' <"$1" | sed -e '1,/^[[:space:]]*$/d' -e '/^=/,$d' -e '/^-----END/,$d' | base64 -d >"$2" 2>/dev/null &&
    [ -s "$2" ]
}

need() {
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || die "this needs '$tool', which is not installed"
  done
}

need_downloader() {
  command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 ||
    die "this needs curl or wget, and neither is installed"
}

# glibc 2.31 or newer: the builds come from Debian 11.
check_glibc() {
  libc=$(getconf GNU_LIBC_VERSION 2>/dev/null) || libc=
  case $libc in
    "glibc "*) libc=${libc#glibc } ;;
    *) refuse "kanshi_gui needs the GNU C library (glibc 2.31 or newer); this system has none (musl?). It can be built from source: https://github.com/nurkert/kanshi_gui#build-from-source" ;;
  esac
  libc_major=${libc%%.*}
  libc_minor=${libc#*.}
  libc_minor=${libc_minor%%.*}
  case $libc_major$libc_minor in
    '' | *[!0-9]*) return 0 ;;
  esac
  if [ "$libc_major" -lt 2 ] || { [ "$libc_major" -eq 2 ] && [ "$libc_minor" -lt 31 ]; }; then
    refuse "glibc $libc is too old; kanshi_gui needs 2.31 or newer (Debian 11, Ubuntu 20.04)."
  fi
}

# How kanshi_gui is installed now: deb, rpm, pacman, tarball or nothing.
installed_as() {
  if command -v dpkg-query >/dev/null 2>&1 &&
    dpkg-query -W -f '${Status}' "$PACKAGE" 2>/dev/null | grep -q 'ok installed'; then
    echo deb
  elif command -v rpm >/dev/null 2>&1 && rpm -q "$PACKAGE" >/dev/null 2>&1; then
    echo rpm
  elif command -v pacman >/dev/null 2>&1 && pacman -Qq "$ARCH_PACKAGE" >/dev/null 2>&1; then
    echo pacman
  elif [ -d "$prefix/lib/kanshi_gui" ]; then
    echo tarball
  fi
}

rpm_manager() {
  if command -v dnf >/dev/null 2>&1; then
    echo dnf
  elif command -v zypper >/dev/null 2>&1; then
    echo zypper
  fi
}

choose_method() {
  family=$(linux_family)
  if [ -n "$opt_method" ]; then
    method=$opt_method
    method_why="--method $opt_method"
    case $method in
      apt) command -v apt-get >/dev/null 2>&1 || die "--method apt needs apt-get" ;;
      rpm) [ -n "$(rpm_manager)" ] || die "--method rpm needs dnf or zypper" ;;
      pkgbuild)
        command -v makepkg >/dev/null 2>&1 || die "--method pkgbuild needs makepkg (pacman -S --needed base-devel)"
        [ "$(id -u)" != 0 ] || die "--method pkgbuild cannot run as root; makepkg refuses it"
        ;;
    esac
    return 0
  fi
  method=tarball
  case $family in
    debian)
      if command -v apt-get >/dev/null 2>&1; then
        method=apt
        method_why="$distro_name uses APT"
      else
        method_why="no apt-get found"
      fi
      ;;
    fedora | suse)
      if [ -n "$(rpm_manager)" ]; then
        method=rpm
        method_why="$distro_name uses $(rpm_manager)"
      else
        method_why="neither dnf nor zypper found"
      fi
      ;;
    arch)
      if ! command -v makepkg >/dev/null 2>&1; then
        method_why="no makepkg found (it comes with base-devel)"
      elif [ "$(id -u)" = 0 ]; then
        method_why="makepkg does not run as root"
      else
        method=pkgbuild
        method_why="$distro_name uses pacman"
      fi
      ;;
    *)
      if [ "$distro_id" = nixos ]; then
        refuse "The release is built for systems with the usual /usr and /lib layout and does not start on NixOS as it is. Build it from source, or pass --method tarball if you run it through nix-ld."
      fi
      method_why="no package for $distro_name"
      ;;
  esac
}

# The newest release is where /releases/latest redirects to.
resolve_version() {
  version=$opt_version
  if [ -z "$version" ]; then
    case $releases_url in
      https://*) ;;
      *) die "with $releases_url as the releases base, --version is required" ;;
    esac
    command -v curl >/dev/null 2>&1 ||
      die "finding the newest release needs curl; install it, or name the release: --version 2.5.0+64"
    latest=$(curl -fsSLI --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 \
      -o /dev/null -w '%{url_effective}' "$releases_url/latest") || latest=
    version=${latest##*/}
    version=${version#v}
    case $version in
      *%2B*) version=${version%%\%2B*}+${version#*%2B} ;;
      *%2b*) version=${version%%\%2b*}+${version#*%2b} ;;
    esac
    valid_version "$version" ||
      die "could not find the newest release at $releases_url/latest; pass --version, e.g. --version 2.5.0+64"
  fi
  # The + of the tag, written the way a URL wants it.
  case $version in
    *+*) base="$releases_url/download/v${version%%+*}%2B${version#*+}" ;;
    *) base="$releases_url/download/v$version" ;;
  esac
  case $releases_url in
    file://*) base="$releases_url/download/v$version" ;;
  esac
}

setup_root() {
  sudo=
  case $method in
    apt | rpm) ;;
    tarball)
      # Only a prefix this user cannot write to needs root.
      probe=$prefix
      while [ ! -e "$probe" ] && [ "$probe" != / ]; do probe=$(dirname "$probe"); done
      [ -w "$probe" ] && return 0
      ;;
    *) return 0 ;;
  esac
  [ "$(id -u)" = 0 ] && return 0
  if command -v sudo >/dev/null 2>&1; then
    sudo=sudo
  elif command -v doas >/dev/null 2>&1; then
    sudo=doas
  elif [ "$opt_dry" = 1 ]; then
    sudo=sudo
  else
    die "this step needs root, and neither sudo nor doas is installed; run this as root"
  fi
}

# ---- The methods. Each runs twice: once as the plan, once for real. --------

# Everything is downloaded and checked first, still without root: the .deb of
# the release against SHA256SUMS, the repository's key against its pinned
# SHA-256. Only then come the steps with sudo. The first installation is
# exactly that .deb; later versions arrive from the repository.
steps_apt() {
  apt_keyring=/usr/share/keyrings/nurkert-archive-keyring.gpg
  apt_list=/etc/apt/sources.list.d/nurkert.list
  apt_line="deb [signed-by=$apt_keyring] $apt_url stable main"
  fetch_verified "*_$deb_arch.deb"
  apt_deb=$asset
  with_repo=1
  if [ "$phase" = plan ]; then
    printf '    %s\n' "download $apt_url/KEY.gpg, check its SHA-256 against the pin in this script"
  elif ! fetch "$apt_url/KEY.gpg" "$tmp/KEY.gpg"; then
    warn "could not reach $apt_url, so the repository is left out: this installs $version, and later versions need this script again."
    with_repo=0
  else
    apt_key_have=$(sha256_of "$tmp/KEY.gpg") || die "could not compute the checksum of KEY.gpg"
    if [ "$apt_key_have" != "$apt_key_sha256" ]; then
      die "the key from $apt_url/KEY.gpg has SHA-256 $apt_key_have, but this script expects $apt_key_sha256. Nothing was installed. If the repository changed its key on purpose, a new version of this script names the new one: $SITE/install"
    fi
    dearmor "$tmp/KEY.gpg" "$tmp/keyring.gpg" || die "could not decode $apt_url/KEY.gpg"
    say "Key matches the pin: $apt_url/KEY.gpg"
  fi
  # apt reads a local package as its own user _apt; the temporary directory is
  # private to you until here.
  run chmod 0755 "$tmp"
  run chmod 0644 "$tmp/$apt_deb"
  if [ "$with_repo" = 1 ]; then
    if [ "$phase" = run ] && [ -f "$apt_keyring" ] &&
      [ "$(sha256_of "$apt_keyring")" = "$(sha256_of "$tmp/keyring.gpg")" ]; then
      say "The key is already in $apt_keyring"
    else
      [ -d /usr/share/keyrings ] || as_root mkdir -p /usr/share/keyrings
      as_root install -m 0644 "$tmp/keyring.gpg" "$apt_keyring"
    fi
    if [ -f "$apt_list" ] && grep -qxF "$apt_line" "$apt_list" 2>/dev/null; then
      [ "$phase" = plan ] || say "The source is already in $apt_list"
    else
      [ "$phase" = plan ] || printf '%s\n' "$apt_line" >"$tmp/nurkert.list"
      as_root install -m 0644 "$tmp/nurkert.list" "$apt_list"
    fi
  fi
  as_root apt-get update
  as_root apt-get install -y "$tmp/$apt_deb"
}

# The .rpm is not signed; its checksum has been compared with SHA256SUMS
# above. dnf does not ask a local file for a signature; zypper does, and is
# told that this one file has none.
steps_rpm() {
  fetch_verified "*.$rpm_arch.rpm"
  case $(rpm_manager) in
    dnf) as_root dnf install -y "$tmp/$asset" ;;
    zypper) as_root zypper --non-interactive install --allow-unsigned-rpm "$tmp/$asset" ;;
  esac
}

# makepkg downloads the release archive itself and checks it against the
# SHA-256 in the PKGBUILD, which in turn was checked against SHA256SUMS.
# pacman then knows the package and removes it like any other.
steps_pkgbuild() {
  fetch_verified PKGBUILD
  run mkdir "$tmp/pkg"
  run cp "$tmp/PKGBUILD" "$tmp/pkg/PKGBUILD"
  if [ "$phase" = plan ]; then
    printf '    %s\n' "cd $tmp/pkg && makepkg --syncdeps --install --noconfirm   (asks for your password through sudo)"
    return 0
  fi
  say "+ cd $tmp/pkg && makepkg --syncdeps --install --noconfirm"
  if [ "$tty" = 1 ]; then
    (cd "$tmp/pkg" && makepkg --syncdeps --install --noconfirm) </dev/tty
  else
    (cd "$tmp/pkg" && makepkg --syncdeps --install --noconfirm) </dev/null
  fi || die "makepkg failed. Nothing of kanshi_gui was installed."
}

# The archive carries its own installer, the same one the packages are built
# with; this only unpacks it and tells it where to install.
steps_tarball() {
  fetch_verified "*-linux-$tar_arch.tar.gz"
  run mkdir "$tmp/unpacked"
  run tar -xzf "$tmp/$asset" -C "$tmp/unpacked"
  if [ "$phase" = plan ]; then
    printf '    %s\n' "PREFIX=$prefix sh $tmp/unpacked/kanshi-gui-*/install.sh$tarball_mode"
    return 0
  fi
  installer=
  for candidate in "$tmp"/unpacked/*/install.sh; do
    [ -f "$candidate" ] && installer=$candidate
  done
  [ -n "$installer" ] || die "the archive $asset has no install.sh. Nothing was changed."
  # shellcheck disable=SC2086 # tarball_mode is one word or none
  as_root env PREFIX="$prefix" sh "$installer" $tarball_mode
}

# ---- Removing ---------------------------------------------------------------

steps_uninstall() {
  case $found in
    deb)
      as_root apt-get remove -y "$PACKAGE"
      ;;
    rpm)
      case $(rpm_manager) in
        dnf) as_root dnf remove -y "$PACKAGE" ;;
        zypper) as_root zypper --non-interactive remove "$PACKAGE" ;;
        *) as_root rpm -e "$PACKAGE" ;;
      esac
      ;;
    pacman) as_root pacman -R --noconfirm "$ARCH_PACKAGE" ;;
    tarball)
      # The archive's installer holds the one list of installed files, so it
      # is what removes them.
      tarball_mode=' --uninstall'
      steps_tarball
      ;;
  esac
}

uninstall() {
  if [ -n "$opt_prefix" ]; then
    # A prefix names an archive installation, and only that one is meant: a
    # package that is installed as well stays.
    found=
    [ ! -d "$prefix/lib/kanshi_gui" ] || found=tarball
  else
    found=$(installed_as)
  fi
  if [ -z "$found" ]; then
    if [ -n "$opt_prefix" ]; then
      say "No archive installation of kanshi_gui in $prefix (no $prefix/lib/kanshi_gui)."
    else
      say "kanshi_gui is not installed here (no package $PACKAGE, nothing in $prefix/lib/kanshi_gui)."
      say "For an archive installed elsewhere, pass the same --prefix it was installed with."
    fi
    exit 0
  fi
  method=$found
  case $found in
    deb | rpm | pacman) method=apt ;;
  esac
  setup_root
  if [ "$found" = tarball ]; then
    check_glibc
    need tar gzip
    need_downloader
    make_tmp
    resolve_version
    fetch "$base/SHA256SUMS" "$tmp/SHA256SUMS" || die "could not download $base/SHA256SUMS"
  fi
  say "kanshi_gui uninstaller"
  say "  System:  $distro_name ($arch)"
  case $found in
    tarball) say "  Found:   an archive installation in $prefix" ;;
    *) say "  Found:   the package ($found)" ;;
  esac
  say ""
  say "Steps:"
  steps_uninstall
  say ""
  if [ "$opt_dry" = 1 ]; then
    say "Dry run: nothing was changed."
    exit 0
  fi
  ask "Go ahead?" || {
    say "Stopped. Nothing was changed."
    exit 1
  }
  phase=run
  steps_uninstall
  say ""
  say "kanshi_gui is removed. Your kanshi config (~/.config/kanshi/config) and the"
  say "app's settings (~/.config/kanshi-gui) are kept; kanshi goes on using the config."
  if [ "$found" = deb ] && [ -f /etc/apt/sources.list.d/nurkert.list ]; then
    say "The APT source /etc/apt/sources.list.d/nurkert.list and its key in"
    say "/usr/share/keyrings/nurkert-archive-keyring.gpg stay: other packages may come"
    say "from the same repository. Delete the two files if nothing else does."
  fi
}

# ---- Installing -------------------------------------------------------------

show_plan() {
  say "kanshi_gui installer"
  say "  System:  $distro_name ($arch)"
  case $method in
    apt) say "  Method:  .deb with apt-get, and the APT repository $apt_url ($method_why)" ;;
    rpm) say "  Method:  .rpm with $(rpm_manager) ($method_why)" ;;
    pkgbuild) say "  Method:  package $ARCH_PACKAGE, built with makepkg ($method_why)" ;;
    tarball) say "  Method:  archive to $prefix ($method_why)" ;;
  esac
  say "  Version: $version"
  found=$(installed_as)
  case $found in
    '') ;;
    tarball) say "  Found:   an archive installation in $prefix" ;;
    *) say "  Found:   the package ($found)" ;;
  esac
  case $found:$method in
    :* | deb:apt | rpm:rpm | pacman:pkgbuild | tarball:tarball) ;;
    *)
      say ""
      warn "kanshi_gui is already installed another way ($found). Remove that first, or the two get in each other's way:"
      warn "  curl -fsSL $SITE/install | sh -s -- --uninstall"
      ;;
  esac
  say ""
  say "The releases are not signed. The checksum from SHA256SUMS protects against a"
  say "damaged download, not against a tampered release."
  if [ "$method" = apt ]; then
    say "The key of $apt_url is pinned in this script (SHA-256 of KEY.gpg); APT checks"
    say "the repository's signature with it for every later version."
  fi
  say ""
  if [ -n "$sudo" ]; then
    say "Steps (lines starting with $sudo ask for your password):"
  else
    say "Steps:"
  fi
}

# What the archive cannot bring along; the packages name these as
# dependencies and the package manager fetches them.
check_tarball_needs() {
  missing=
  command -v kanshi >/dev/null 2>&1 || missing="$missing kanshi"
  if command -v ldconfig >/dev/null 2>&1 && ! ldconfig -p 2>/dev/null | grep -q 'libgtk-3\.so\.0'; then
    missing="$missing gtk3"
  fi
  if [ -n "$missing" ]; then
    say ""
    warn "not installed, and needed to run kanshi_gui:$missing"
    warn "Install them with your package manager; the archive cannot bring them along."
  fi
}

after_install() {
  say ""
  say "kanshi_gui $version is installed. Start it from your app launcher, or run: kanshi_gui"
  case $method in
    apt)
      if [ "$with_repo" = 1 ]; then
        say "Updates come with your system's updates (apt upgrade)."
      else
        say "For a newer version, run this script again."
      fi
      ;;
    *) say "For a newer version, run this script again." ;;
  esac
  if [ "$method" = tarball ]; then
    check_tarball_needs
    case ":${PATH:-}:" in
      *":$prefix/bin:"*) ;;
      *)
        say ""
        warn "$prefix/bin is not on your PATH. kanshi runs kanshi_gui's helpers from its config, so it has to be on the PATH of your session, not only of this shell."
        ;;
    esac
  fi
  say "To remove it: curl -fsSL $SITE/install | sh -s -- --uninstall"
}

make_tmp() {
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/kanshi-gui-install.XXXXXX") || die "could not create a temporary directory"
}

cleanup() {
  if [ -n "${tmp:-}" ] && [ -d "$tmp" ]; then
    rm -rf "$tmp"
  fi
}

main() {
  phase=plan
  tmp=
  sudo=
  with_repo=0
  tarball_mode=
  parse_args "$@"
  detect_platform
  tty=0
  if have_tty; then
    tty=1
  elif [ "$opt_dry" = 0 ] && [ "$opt_yes" = 0 ]; then
    die "no terminal to ask on. Read the script, then run it with --yes, or try --dry-run first:
  curl -fsSL $SITE/install | sh -s -- --yes"
  fi

  releases_url=${KANSHI_GUI_RELEASES_URL:-https://github.com/nurkert/kanshi_gui/releases}
  releases_url=${releases_url%/}
  apt_url=${KANSHI_GUI_APT_URL:-https://apt.nurkert.de}
  apt_url=${apt_url%/}
  # SHA-256 of https://apt.nurkert.de/KEY.gpg, the key "Nurkert APT", fingerprint
  # 0FE4 E9CF DD78 E971 5BBF  01F6 454A D85D A868 B52A. When that key changes:
  # check the new fingerprint with
  # `curl -fsSL https://apt.nurkert.de/KEY.gpg | gpg --show-keys`, put the
  # output of `curl -fsSL https://apt.nurkert.de/KEY.gpg | sha256sum` here and
  # publish the website; until then this script refuses the new key.
  apt_key_sha256=${KANSHI_GUI_APT_KEY_SHA256:-494ddc464b098c3e76a940516d4831adfc3d046440c93dd16bdde0f4c85d1489}
  check_url "$releases_url"
  check_url "$apt_url"
  if [ -n "$opt_prefix" ]; then
    prefix=$opt_prefix
  elif [ "$(id -u)" = 0 ]; then
    prefix=/usr/local
  else
    prefix=${HOME:?HOME is not set}/.local
  fi

  if [ "$opt_uninstall" = 1 ]; then
    [ -z "$opt_method" ] || die "--method does not apply to --uninstall, which finds out how kanshi_gui was installed"
    uninstall
    exit 0
  fi

  choose_method
  [ -z "$opt_prefix" ] || [ "$method" = tarball ] || die "--prefix applies to the archive method (tarball) only"
  check_glibc
  need_downloader
  need mktemp
  case $method in
    apt) need tr sed base64 grep install ;;
    tarball) need tar gzip ;;
  esac
  setup_root
  resolve_version
  # SHA256SUMS names the files of the release, so it is fetched before the
  # plan is shown. That writes to a temporary directory and nowhere else.
  make_tmp
  fetch "$base/SHA256SUMS" "$tmp/SHA256SUMS" ||
    die "could not download $base/SHA256SUMS. Releases before 2.5.0 have none; this script installs 2.5.0 and newer."

  show_plan
  "steps_$method"
  say ""
  if [ "$opt_dry" = 1 ]; then
    say "Dry run: nothing was changed."
    exit 0
  fi
  ask "Go ahead?" || {
    say "Stopped. Nothing was changed."
    exit 1
  }
  phase=run
  "steps_$method"
  after_install
}

main "$@"
