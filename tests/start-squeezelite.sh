#!/bin/bash
#
# Tests for packages/squeezelite/src/start-squeezelite.
#
# The script uses absolute paths, so the tests put mocks there and must run
# in a disposable container, never on a device:
#
#   tests/start-squeezelite.sh
#
# runs itself as root in debian:trixie through docker.

set -u

if [ "${1:-}" != "--in-container" ]; then
  repo="$(cd "$(dirname "$0")/.." && pwd)"
  exec docker run --rm -v "$repo:/src:ro" debian:trixie \
    bash /src/tests/start-squeezelite.sh --in-container
fi

export MOCK_ARGS=/tmp/args
FAILURES=0

mock() {
  printf '#!/bin/bash\n%s\n' "$2" > "$1"
  chmod +x "$1"
}
# shellcheck disable=SC2016 # expanded by the mocks, not here
{
mock /usr/bin/config-soundcard 'case "$1" in
  --detect) exit "${MOCK_NO_CARD:-0}" ;;
  --hw) echo "${MOCK_CARD-2}" ;;
  --volume-control-softvol) echo "${MOCK_MIXER-Digital}" ;;
esac'
mock /usr/bin/config-db 'name="MOCK_${2#squeezelite.}"
[ -n "${!name:-}" ] && echo "${!name}"'
mock /usr/local/bin/hostnamectl 'echo "${MOCK_PRETTY-Living Room}"'
mock /usr/local/bin/hostname 'echo "${MOCK_HOST-player}"'
mock /usr/bin/squeezelite 'printf "%s\n" "$@" > "$MOCK_ARGS"'
}

run() {
  rm -f "$MOCK_ARGS"
  OUTPUT=$(env -u XDG_RUNTIME_DIR -u XDG_SESSION_ID "$@" \
    sh /src/packages/squeezelite/src/start-squeezelite 2>&1)
  STATUS=$?
}
check() {
  local description="$1"
  shift
  if "$@"; then
    echo "ok - $description"
  else
    echo "not ok - $description: $OUTPUT"
    FAILURES=$((FAILURES + 1))
  fi
}
option() { [ "$(grep -xF -A1 -- "$1" "$MOCK_ARGS" | tail -1)" = "$2" ]; }
without() { [ -e "$MOCK_ARGS" ] && ! grep -qxF -- "$1" "$MOCK_ARGS"; }
not_started() { [ ! -e "$MOCK_ARGS" ]; }

run env
check "announces the pretty hostname" option -n "Living Room"
check "uses the mixer" option -V Digital
check "uses the sound card" option -O hw:2
check "default: ALSA parameters" option -a 10240:10240:24_3:0
check "default: idle timeout" option -C 1
check "default: sample rate" option -r 192000
check "default: no fixed server" without -s

run env MOCK_alsaparams=80:4:16:1 MOCK_idletimeout=5 MOCK_maxsamplerate=96000 MOCK_server=10.0.0.5
check "setting: ALSA parameters" option -a 80:4:16:1
check "setting: idle timeout" option -C 5
check "setting: sample rate" option -r 96000
check "setting: server" option -s 10.0.0.5

run env MOCK_MIXER= MOCK_CARD=
check "works without a mixer" without -V
check "falls back to the first sound card" option -O hw:0
run env MOCK_PRETTY=localhost
check "falls back to the hostname" option -n player
run env MOCK_PRETTY= MOCK_HOST=localhost
check "falls back to HiFiBerry" option -n HiFiBerry

run env MOCK_NO_CARD=1
check "does not start without a sound card" not_started
check "and that is not an error" [ "$STATUS" -eq 0 ]

if [ "$FAILURES" -ne 0 ]; then
  echo "$FAILURES failure(s)"
  exit 1
fi
echo "all passed"
