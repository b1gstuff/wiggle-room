#!/bin/zsh
set -eu
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "${0:A:h}"
destination="${1:-$PWD/build}"
mkdir -p "$destination"
destination="${destination:A}"
app="$destination/Wiggle Room.app"
if [[ -e "$app" || -h "$app" ]]; then
    echo "Choose an output directory that does not contain Wiggle Room.app." >&2
    exit 1
fi
scratch="${WIGGLEROOM_WORK:-$(mktemp -d "${TMPDIR:-/private/tmp}/WiggleRoomBuild.XXXXXXXX")}"
mkdir -p "$scratch/modules" "$scratch/WiggleRoom.iconset"
flags=(-swift-version 6 -target "$(uname -m)-apple-macosx15.0" -module-cache-path "$scratch/modules" -O -whole-module-optimization -parse-as-library)
xcrun swiftc -swift-version 6 -module-cache-path "$scratch/modules" Icon.swift -o "$scratch/icon"
"$scratch/icon" "$scratch/WiggleRoom.iconset"
/usr/bin/iconutil -c icns "$scratch/WiggleRoom.iconset" -o "$scratch/WiggleRoom.icns"
xcrun swiftc "${flags[@]}" Sources/Boundary.swift Service/*.swift -o "$scratch/WiggleRoomPlanner"
xcrun swiftc "${flags[@]}" Sources/*.swift -o "$scratch/WiggleRoom"
service="$app/Contents/XPCServices/local.wiggleroom.StorageMenu.Planner.xpc"
mkdir -p "$service/Contents/MacOS" "$service/Contents/Resources" "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$scratch/WiggleRoom" "$app/Contents/MacOS/WiggleRoom"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp "$scratch/WiggleRoom.icns" "$app/Contents/Resources/"
cp "$scratch/WiggleRoomPlanner" "$service/Contents/MacOS/WiggleRoomPlanner"
cp Service/Info.plist "$service/Contents/Info.plist"
cp Service/Planner.args "$service/Contents/Resources/"
/usr/bin/plutil -lint "$app/Contents/Info.plist" "$service/Contents/Info.plist" Resources/WiggleRoom.entitlements Service/Planner.entitlements
/usr/bin/codesign --force --sign - --options runtime --timestamp=none --entitlements Service/Planner.entitlements "$service"
/usr/bin/codesign --force --sign - --options runtime --timestamp=none --entitlements Resources/WiggleRoom.entitlements "$app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
echo "$app"
