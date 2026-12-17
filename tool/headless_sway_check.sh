#!/usr/bin/env bash
# Runs the workspace helper against a real sway and a real kanshi, headless,
# in a throwaway HOME and runtime directory.
#
# The unit tests drive the helper with a model of sway (test/fakes). This is
# the check that the model is right: that sway really appends to a
# workspace's list of screens, really forgets them on a reload, and that
# kanshi really matches the generated profiles the way the app relies on.
#
#   tool/headless_sway_check.sh
#
# Needs sway (or SwayFX), kanshi, swaymsg, python3 and the Dart SDK. It never
# touches the session it is started from: SWAYSOCK and WAYLAND_DISPLAY are
# dropped before anything starts, and the journal, notifications and
# wl-mirror are replaced by stand-ins that only write a log.
#
# SwayFX needs a GPU render node even headless; plain sway also runs with
# WLR_RENDERER=pixman.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
for tool in sway swaymsg kanshi kanshictl python3 dart; do
  command -v "$tool" >/dev/null 2>&1 || { echo "missing: $tool" >&2; exit 2; }
done

unset SWAYSOCK WAYLAND_DISPLAY DISPLAY I3SOCK DBUS_SESSION_BUS_ADDRESS
R="$(mktemp -d "${TMPDIR:-/tmp}/kanshi-gui-check.XXXXXX")"
export HOME="$R/home" XDG_RUNTIME_DIR="$R/rt" XDG_CONFIG_HOME="$R/home/.config"
mkdir -p "$HOME/.config/kanshi" "$HOME/.config/kanshi-gui" "$XDG_RUNTIME_DIR" "$R/bin"
chmod 700 "$XDG_RUNTIME_DIR"
LOG="$R/helper.log"
: > "$LOG"

echo "compiling the helper…"
dart compile exe "$ROOT/bin/kanshi_gui_workspaced.dart" \
  -o "$R/bin/kanshi-gui-workspaced" >/dev/null 2>&1 \
  || { echo "the helper did not compile" >&2; exit 2; }

# Stand-ins. `logger -t TAG MESSAGE` → the log; notify-send answers with
# whatever $R/answer holds; gdbus claims a notification daemon with actions.
cat > "$R/bin/logger" <<STUB
#!/bin/sh
shift 2
echo "\$*" >> "$LOG"
STUB
cat > "$R/bin/notify-send" <<STUB
#!/bin/sh
case "\$1" in --help) echo "  -A, --action=[NAME=]Text"; exit 0;; esac
echo "notify-send \$*" >> "$LOG"
cat "$R/answer" 2>/dev/null
STUB
cat > "$R/bin/gdbus" <<'STUB'
#!/bin/sh
echo "(['actions', 'body'],)"
STUB
for name in wl-mirror kanshi-gui-mirror; do
  cat > "$R/bin/$name" <<STUB
#!/bin/sh
echo "$name \$*" >> "$LOG"
STUB
done
chmod +x "$R"/bin/*
export PATH="$R/bin:$PATH"

echo '{"workspaceManagement":"interleaved"}' > "$HOME/.config/kanshi-gui/settings.json"
: > "$R/sway.conf"
WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=2 WLR_LIBINPUT_NO_DEVICES=1 \
  sway -c "$R/sway.conf" > "$R/sway.log" 2>&1 &
SWAY_PID=$!
KANSHI_PID=
cleanup() {
  [ -n "$KANSHI_PID" ] && kill "$KANSHI_PID" 2>/dev/null
  kill "$SWAY_PID" 2>/dev/null
  wait 2>/dev/null
  [ "${KEEP:-}" = 1 ] && echo "kept: $R" || rm -rf "$R"
}
trap cleanup EXIT

SOCK=
for _ in $(seq 50); do
  SOCK="$(ls "$XDG_RUNTIME_DIR"/sway-ipc.*.sock 2>/dev/null | head -1)"
  [ -n "$SOCK" ] && break
  sleep 0.1
done
if [ -z "$SOCK" ]; then
  echo "sway did not start:" >&2
  tail -5 "$R/sway.log" >&2
  exit 2
fi
export SWAYSOCK="$SOCK"
WAYLAND_DISPLAY="$(ls "$XDG_RUNTIME_DIR" | grep -E '^wayland-[0-9]+$' | head -1)"
export WAYLAND_DISPLAY

# "name@output name@output …", sorted by name.
workspaces() {
  swaymsg -t get_workspaces | python3 -c '
import sys, json
print(" ".join(sorted("%s@%s" % (w["name"], w["output"]) for w in json.load(sys.stdin))))'
}

FAILED=0
check() { # description, haystack, needle
  if printf '%s' "$2" | grep -qF -- "$3"; then
    echo "  ok    $1"
  else
    echo "  FAIL  $1"
    echo "        wanted: $3"
    echo "        got:    $2"
    FAILED=1
  fi
}

# HEADLESS-2 on the LEFT: the other way round than sway creates them.
cat > "$HOME/.config/kanshi/config" <<'CFG'
profile 'Two' {
    output 'HEADLESS-1' enable position 1920,0
    output 'HEADLESS-2' enable position 0,0
    exec kanshi-gui-workspaced --from-kanshi
}
CFG

echo "1. declaring for the screens that are on"
kanshi-gui-workspaced --once --move -q
swaymsg workspace 4 >/dev/null; swaymsg workspace 3 >/dev/null
now="$(workspaces)"
check "workspace 3 is born on the left screen" "$now" "3@HEADLESS-2"
check "workspace 4 is born on the right screen" "$now" "4@HEADLESS-1"
check "what sway was told is noted" \
  "$(cat "$XDG_RUNTIME_DIR/kanshi-gui-workspace-displays")" \
  "$(printf '1\tHEADLESS-2\tHEADLESS-1')"

echo "2. a third screen to the left of both: the old lists lead astray"
swaymsg create_output >/dev/null
sleep 0.5
cat > "$HOME/.config/kanshi/config" <<'CFG'
profile 'Three' {
    output 'HEADLESS-3' enable position 0,0
    output 'HEADLESS-2' enable position 1920,0
    output 'HEADLESS-1' enable position 3840,0
    exec kanshi-gui-workspaced --from-kanshi
}
CFG
out="$(kanshi-gui-workspaced --once --move 2>&1)"
check "the helper reloads sway so it forgets" "$out" "reloading sway so it forgets"
swaymsg workspace 7 >/dev/null; swaymsg workspace 5 >/dev/null
now="$(workspaces)"
check "workspace 7 is born on the new left screen" "$now" "7@HEADLESS-3"
check "workspace 5 is born on the middle screen" "$now" "5@HEADLESS-2"

echo "3. kanshi runs the helper, and asks about one screen more"
swaymsg -- output HEADLESS-3 unplug >/dev/null 2>&1
sleep 0.5
cat > "$HOME/.config/kanshi/config" <<'CFG'
# a note of the user's
profile 'Two' {
    output 'HEADLESS-1' enable position 1920,0
    output 'HEADLESS-2' enable position 0,0
    exec kanshi-gui-workspaced --from-kanshi
}

# kanshi_gui:generated
profile 'kanshi_gui-alone-00000001' {
    output 'HEADLESS-1' enable
}

profile 'kanshi_gui-new-00000002' {
    output 'HEADLESS-1'
    output 'HEADLESS-2'
    output *
    exec kanshi-gui-workspaced --new-display
}
CFG
echo extend > "$R/answer"
: > "$LOG"
kanshi > "$R/kanshi.log" 2>&1 &
KANSHI_PID=$!
sleep 2.5
check "kanshi applied the setup" "$(cat "$R/kanshi.log")" "configuration for profile 'Two' applied"
check "and started the helper, which declared" "$(cat "$LOG")" "Two: "
swaymsg create_output >/dev/null
sleep 7
check "kanshi matched the profile for one screen more" "$(cat "$R/kanshi.log")" \
  "applying profile 'kanshi_gui-new-00000002'"
check "the helper asked once" "$(grep -c '^notify-send --app-name' "$LOG")" "1"
config="$(cat "$HOME/.config/kanshi/config")"
# A headless output offers no modes, so kanshi cannot apply a profile that
# names one, and the helper has to put the file back. On a real screen the
# same run ends with the setup written; either way the user's file is whole.
if grep -q "could not apply the new setup" "$LOG"; then
  check "kanshi refused the setup, and the file is as it was" "$config" "profile 'kanshi_gui-new-00000002'"
  check "…with nothing left behind" "$(printf '%s' "$config" | grep -c "^profile ")" "3"
else
  check "the answer became a setup" "$config" "profile 'Two + "
  check "…in front of the generated ones" \
    "$(printf '%s' "$config" | grep -n "^profile \|generated" | tr '\n' ' ')" "Two + "
fi
check "the user's note is still there" "$config" "# a note of the user's"

echo
if [ "$FAILED" = 0 ]; then
  echo "all checks passed"
else
  echo "some checks FAILED (KEEP=1 keeps the directory for a look)"
fi
exit "$FAILED"
