#!/bin/bash
# Retakes the screenshots in this folder with sample data. See README.md here.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(cd "$(mktemp -d)" && pwd -P)
app=$work/src/Bunkai.app
pid=
finish() {
  [ -z "$pid" ] || kill "$pid" 2>/dev/null || true
  # Or macOS may later open this copy instead of the installed one.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app" 2>/dev/null || true
  rm -rf "$work"
}
trap finish EXIT

mkdir -p "$work/src" "$work/bin" "$work/out"
cp "$here/gh" "$work/bin/gh"
(cd "$here/.." && git ls-files -co --exclude-standard | tar -cf - -T -) | tar -xf - -C "$work/src"
/usr/bin/python3 "$here/sample.py" "$here/.." "$work"
/usr/bin/python3 "$here/demo_app.py" "$work"
"$work/src/make-app.sh"

open -n -a "$app" --env HOME="$work/home"
for _ in $(seq 50); do [ -s "$work/home/window" ] && break; sleep 0.2; done
[ -s "$work/home/window" ] || { echo "The demo app did not open a window" >&2; exit 1; }
pid=$(pgrep -f "^$app/Contents/MacOS/Bunkai$")
sleep 2 # The first scan.

keys() { for k in "$@"; do echo "$k" > "$work/home/keys.new"; mv "$work/home/keys.new" "$work/home/keys"; sleep 0.3; done; }
shot() { keys front; sleep 0.4; screencapture -x -o -l"$(cat "$work/home/window")" "$work/out/$1.png"; echo "Took $1.png"; }

keys front j j j j              # a worktree with conflicts
shot worktrees
keys g g g t; sleep 1; keys j   # the second issue
shot issues
keys g t; sleep 1
shot pull-requests
keys d; sleep 1; keys J J; sleep 1 # the third file of the first pull request
keys ] c ] c ] c ] c            # its fourth change, with the discussion
shot changes

if [ -s "$work/unanswered" ]; then
  echo "Bunkai asked GitHub for something the sample data does not have, so nothing was replaced:" >&2
  cut -c1-300 "$work/unanswered" >&2
  exit 1
fi
# Keys that do not arrive leave the same picture every time.
[ "$(md5 -q "$work"/out/*.png | sort -u | wc -l)" -eq 4 ] || { echo "Some screenshots are the same, so nothing was replaced" >&2; exit 1; }
cp "$work"/out/*.png "$here/"
echo "Done. Look at the pictures before you commit them."
