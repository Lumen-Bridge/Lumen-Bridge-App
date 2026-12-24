#!/usr/bin/env bash
# Run under xvfb-run with a private session bus. The GTK runner shows its
# toplevel only after Flutter delivers the first frame.
set -euo pipefail
binary=build/linux/x64/release/bundle/lm_chat
test -x "$binary"
profile="$(mktemp -d)"
export HOME="$profile"
export XDG_CONFIG_HOME="$profile/config" XDG_DATA_HOME="$profile/data"
export XDG_CACHE_HOME="$profile/cache" XDG_RUNTIME_DIR="$profile"
export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1
"$binary" &
pid=$!
cleanup() {
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  rm -rf -- "$profile"
}
trap cleanup EXIT
for ((i=0; i<120; i++)); do
  kill -0 "$pid" || exit 1
  if xwininfo -name "Lumen Bridge" 2>/dev/null | grep -q 'Map State: IsViewable'; then
    echo "Lumen Bridge displayed its first frame"
    exit 0
  fi
  sleep 0.25
done
echo "No visible application window within 30 seconds" >&2
exit 1
