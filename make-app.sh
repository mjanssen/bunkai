#!/bin/sh
# Builds Bunkai.app next to this script.
# With `install`, also replaces the copy in /Applications and (re)starts it.
set -eu
case "${1:-}" in
  ""|install) ;;
  *) echo "usage: make-app.sh [install]" >&2; exit 2 ;;
esac
cd "$(dirname "$0")"
PATH="$HOME/.blood/bin:$PATH"
app=Bunkai.app/Contents
version=$(sed -n 's/^ *version: "\(.*\)"$/\1/p' app/package.blood)
[ -n "$version" ] || { echo "No version in app/package.blood" >&2; exit 1; }
mkdir -p "$app/MacOS" "$app/Resources"
cp Bunkai.icns fonts/* "$app/Resources/"
blood pkg fetch
blood build bunkai.main -o "$app/MacOS/Bunkai"
cat > "$app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Bunkai</string>
<key>CFBundleIdentifier</key><string>local.bunkai</string>
<key>CFBundleExecutable</key><string>Bunkai</string>
<key>CFBundleIconFile</key><string>Bunkai</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
echo "$version" > "$app/Resources/version"
# Lets the app see that main on GitHub has something newer, see app/update.blood.
echo "${BUNKAI_SOURCE:-$(git rev-parse HEAD 2>/dev/null) $(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)}" > "$app/Resources/source"
codesign --force --sign - Bunkai.app
echo "Built $PWD/Bunkai.app"

[ "${1:-}" = install ] || exit 0
dest=/Applications/Bunkai.app
for copy in "$dest" "$PWD/Bunkai.app"; do
  bin="$copy/Contents/MacOS/Bunkai"
  # Git jobs are the same program with arguments: let a rebase or removal finish first.
  while pgrep -f "^$bin [a-z]" >/dev/null; do echo "Waiting for a git job..."; sleep 1; done
  # An update runs this script from the app itself, which only `-a` finds then. The loop above
  # does not wait for that update because it lacks `-a`.
  if pkill -afx "$bin"; then
    while pgrep -afx "$bin" >/dev/null; do sleep 0.2; done
  fi
done
# Overwriting a signed program in place can make macOS kill the new one, so replace it whole.
rm -rf "$dest"
ditto Bunkai.app "$dest"
open "$dest"
echo "Installed $dest"
