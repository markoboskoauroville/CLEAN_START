#!/bin/sh
# Clean Start (Mantra): built on this Mac (Marko, 25.12.2026), signed "Mantra Apps":
#   heavy run --name "clean start build" --mem 2 -- ./build.sh
# Then: release and install, TAKEOVER.md "Build and install".
set -e
cd "$(dirname "$0")"
V=$(sed -n 's/^let VERSION = \([0-9]*\)/\1/p' app/App.swift)
APP="build/Clean Start (Mantra).app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset
./tools/check_one_title.sh
./tests/leftovers_test.sh
swiftc -O -swift-version 5 -parse-as-library -o "$APP/Contents/MacOS/Clean Start (Mantra)" app/*.swift \
  -framework AppKit -framework SwiftUI -framework Carbon
# the icon, drawn in code (tools/make_icon.swift): CLE / STA over a power symbol, black tile (six-letter-icon.md)
swift tools/make_icon.swift build/icon_1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon_1024.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2)); sips -z $d $d build/icon_1024.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp build/icon_1024.png "$APP/Contents/Resources/six_1024.png"
sed "s/__VERSION__/$V/g" Info.plist > "$APP/Contents/Info.plist"
codesign --force -s "${SIGN:-Mantra Apps}" "$APP"
echo "built $APP (v$V)"
(cd build && ditto -c -k --keepParent "Clean Start (Mantra).app" app.zip)
