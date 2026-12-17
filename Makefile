# Makefile — the usual front door: make, make install, make uninstall.
#
# It holds no logic of its own. Building and staging is scripts/package.sh,
# installing is packaging/tarball/install.sh — the same script the release
# tarball ships — so `sudo make install` and a downloaded tarball put the
# same files in the same places, and neither can drift from the .deb.

PREFIX  ?= /usr/local
DESTDIR ?=

# dpkg's names, because that is what scripts/package.sh keys the staged tree
# by. Flutter cannot cross-compile for Linux, so this is always this machine.
UNAME_M := $(shell uname -m)
ifeq ($(UNAME_M),x86_64)
ARCH := amd64
else ifeq ($(UNAME_M),aarch64)
ARCH := arm64
else
ARCH := $(UNAME_M)
endif

STAGE := build/stage/$(ARCH)

.PHONY: all build install uninstall test deb rpm appimage tarball packages clean help

all: build

## build: flutter build linux --release, compile the workspace helper, stage the install tree
build:
	scripts/package.sh --arch $(ARCH) --formats none

# No dependency on `build`, on purpose. `sudo make install` would otherwise
# run Flutter as root: it leaves a build/ directory and a pub cache owned by
# root behind, and the next ordinary `make` fails on them. Building is done
# as yourself; installing only copies.
## install: copy the staged tree to PREFIX (default /usr/local); honours DESTDIR
install:
	@if [ ! -x "$(STAGE)/usr/lib/kanshi_gui/kanshi_gui" ]; then \
		echo "make install: nothing has been built yet ($(STAGE) is missing)." >&2; \
		echo "Run 'make build' first — as yourself, not through sudo — then install again." >&2; \
		exit 1; \
	fi
	SRCDIR="$(STAGE)" PREFIX="$(PREFIX)" DESTDIR="$(DESTDIR)" sh packaging/tarball/install.sh

## uninstall: remove what `make install` put under PREFIX (same PREFIX / DESTDIR)
uninstall:
	PREFIX="$(PREFIX)" DESTDIR="$(DESTDIR)" sh packaging/tarball/install.sh --uninstall

## test: flutter analyze --fatal-infos && flutter test
test:
	flutter analyze --fatal-infos && flutter test

# Each package target builds first and then packages the staged tree with
# --skip-build, so `make deb rpm` compiles once, not once per format.
## deb: build/dist/kanshi-gui_<version>_<arch>.deb
deb: build
	scripts/package.sh --arch $(ARCH) --skip-build --formats deb

## rpm: build/dist/kanshi-gui-<version>-<build>.<arch>.rpm (needs rpmbuild)
rpm: build
	scripts/package.sh --arch $(ARCH) --skip-build --formats rpm

## appimage: build/dist/kanshi-gui-<version>-<arch>.AppImage (downloads appimagetool once)
appimage: build
	scripts/package.sh --arch $(ARCH) --skip-build --formats appimage

## tarball: build/dist/kanshi-gui-<version>-linux-<arch>.tar.gz with install.sh / uninstall.sh
tarball: build
	scripts/package.sh --arch $(ARCH) --skip-build --formats tar

## packages: all four formats plus SHA256SUMS
packages: build
	scripts/package.sh --arch $(ARCH) --skip-build --formats deb,rpm,appimage,tar

# Only build/. `flutter clean` would also drop .dart_tool and with it the
# resolved dependencies, which nothing here needs gone.
## clean: remove build/ (bundle, staged tree, packages, downloaded tools)
clean:
	rm -rf build

## help: this list
help:
	@echo "kanshi_gui — make targets (PREFIX=$(PREFIX), DESTDIR=$(DESTDIR)):"
	@sed -n 's/^## \([a-z]*\): \(.*\)/  \1|\2/p' $(MAKEFILE_LIST) | awk -F'|' '{printf "%-14s %s\n", $$1, $$2}'
	@echo
	@echo "Typical:  make && sudo make install        (into /usr/local)"
	@echo "          make && make install PREFIX=\$$HOME/.local"
