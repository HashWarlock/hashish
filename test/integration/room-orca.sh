#!/usr/bin/env bash
# Linux integration test. All keyboard input goes to a fresh Xvfb display.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
for bin in node timeout Xvfb xvfb-run xauth xdotool xfwm4 dbus-run-session orca speech-dispatcher spd-say; do
  command -v "$bin" >/dev/null || { echo "Missing $bin" >&2; exit 1; }
done
: "${CHROMIUM_PATH:?Set CHROMIUM_PATH to a local Chromium executable}"
modules=${ORCA_MODULES:-/usr/lib/speech-dispatcher-modules}
configs=${ORCA_CONFIGS:-/etc/speech-dispatcher/modules}
test -x "$modules/sd_espeak-ng" && test -f "$configs/espeak-ng.conf" || {
  echo "Install the eSpeak NG Speech Dispatcher module." >&2; exit 1;
}
tmp=$(mktemp -d /tmp/vroom-orca.XXXXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS SESSION_MANAGER AT_SPI_BUS_ADDRESS
export HOME="$tmp" XDG_CONFIG_HOME="$tmp/config" XDG_CACHE_HOME="$tmp/cache" XDG_RUNTIME_DIR="$tmp/run"
export XDG_SESSION_TYPE=x11 LANG=C.UTF-8 LC_ALL=C.UTF-8 GSETTINGS_BACKEND=memory NO_AT_BRIDGE=0
export SPEECHD_ADDRESS="unix_socket:$tmp/run/sd.sock" ORCA_MODULES="$modules"
mkdir "$tmp"/{run,config,cache,speech,logs}
ln -s "$configs" "$tmp/speech/modules"
cat >"$tmp/speech/speechd.conf" <<'SPEECH'
LogLevel 2
DefaultLanguage "en"
DefaultRate 30
AudioOutputMethod "alsa"
AudioALSADevice "null"
AddModule "espeak-ng" "sd_espeak-ng" "espeak-ng.conf"
DefaultModule espeak-ng
SPEECH
dbus-run-session -- xvfb-run -a -s '-screen 0 1600x1100x24 -nolisten tcp' bash -seu <<'DESKTOP'
pids=()
reader=
stop_reader() {
  # Stop the reader while its speech service and accessibility bus still
  # answer. A failed speech assertion must not hang in the cleanup trap.
  if [[ -n $reader ]]; then
    kill "$reader" 2>/dev/null || true
    for i in {1..40}; do kill -0 "$reader" 2>/dev/null || break; sleep .1; done
    if jobs -pr | grep -Fxq "$reader"; then
      kill -KILL "$reader" 2>/dev/null || true
      wait "$reader" 2>/dev/null || true
      reader=
      echo 'Orca did not close the speech log cleanly.' >&2
      return 1
    fi
    wait "$reader" 2>/dev/null || true
    reader=
  fi
}
cleanup() {
  stop_reader || true
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  wait || true
}
trap cleanup EXIT
xfwm4 --compositor=off >"$HOME/logs/wm" 2>&1 &
pids+=($!)
/usr/libexec/at-spi-bus-launcher --launch-immediately --a11y=1 --screen-reader=1 >"$HOME/logs/at" 2>&1 &
pids+=($!)
speech-dispatcher -s -C "$HOME/speech" -m "$ORCA_MODULES" -t 0 -P "$HOME/run/sd.pid" \
  -L "$HOME/logs" -S "$HOME/run/sd.sock" >"$HOME/logs/dispatcher" 2>&1 &
pids+=($!)
for i in {1..40}; do [ -S "$HOME/run/sd.sock" ] && break; sleep .1; done
test -S "$HOME/run/sd.sock"
timeout 5 spd-say -O | grep -q 'espeak-ng'
orca --version
orca --debug --debug-file "$HOME/logs/orca" >"$HOME/logs/reader" 2>&1 &
reader=$!
for i in {1..80}; do
  grep -q 'SPEECH OUTPUT:' "$HOME/logs/orca" 2>/dev/null && break
  sleep .1
done
kill -0 "$reader"
grep -q 'SPEECH OUTPUT:' "$HOME/logs/orca"
export HASHISH_ROOM_ORCA=1
timeout 120 node --test --test-reporter=spec --test-name-pattern='Room accessibility tree and focus on desktop' \
  test/integration/canvas-ui.mjs
kill -0 "$reader"
# Orca buffers its debug file. Let it close the log before looking for
# speech or checking for a late repeat of the previous error.
stop_reader
node - "$HOME/logs/orca" <<'CHECK'
const assert = require('node:assert/strict');
const log = require('node:fs').readFileSync(process.argv[2],'utf8');
const speech = log.split('\n').filter(line=>line.includes('SPEECH OUTPUT:'));
const phrases = ['Dispatch · View product','New Vroom button','Vroom title entry','Enter a title of 1 to 160 bytes.',
  'Create Vroom button','Vroom message entry','Build Vroom context button','Context changed. Try again.',
  'Vroom context Queue reliability','Bounded queue','Close dialog button','Build Vroom context button'];
// Match only the speech records in order. AT-SPI events can appear in
// the debug log even when the screen reader never announces their text.
const output = speech.join('\n');
let start = 0;
for (const phrase of phrases) {
  const at = output.indexOf(phrase,start);
  assert.ok(at>=0,'Missing Orca announcement for '+phrase);
  start=at+phrase.length;
  console.log('Orca heard',phrase);
}
assert.equal(output.slice(start).includes('Context changed. Try again.'),false,'Stale retry prompt');
CHECK
DESKTOP
