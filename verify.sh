#!/bin/zsh
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "${0:A:h}"
app="${1:-$HOME/Applications/Wiggle Room.app}"
service="$app/Contents/XPCServices/local.wiggleroom.StorageMenu.Planner.xpc"
check_bundle() {
    local bundle="$1" manifest="$2"
    /usr/bin/codesign --verify --strict --verbose=2 "$bundle"
    local actual expected
    actual=$(/usr/bin/codesign -d --entitlements - --xml "$bundle" 2>/dev/null | /usr/bin/plutil -convert xml1 -o - -)
    expected=$(/usr/bin/plutil -convert xml1 -o - "$manifest")
    if [[ -z "$actual" || "$actual" != "$expected" ]]; then
        echo "Unexpected entitlements in $bundle" >&2
        exit 1
    fi
    echo "Entitlements match $manifest"
}
check_bundle "$app" Resources/WiggleRoom.entitlements
check_bundle "$service" Service/Planner.entitlements
/usr/bin/codesign --verify --strict --deep "$app"
