#!/bin/bash
# Builds Alignment Hub.app into .build/, and with --install copies it to
# ~/Applications. Signed with your development certificate, not ad hoc, so
# macOS keeps its Full Disk Access grant across rebuilds.
set -euo pipefail
cd "$(dirname "$0")/.."

identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')}"
[ -n "$identity" ] || { echo "No Apple Development certificate found. Add one in Xcode > Settings > Accounts." >&2; exit 1; }

# The same identifier the phone uses; Local.xcconfig wins over Config.xcconfig.
id="$({ cat App/Config.xcconfig; cat App/Local.xcconfig 2>/dev/null || true; } | awk -F= '/^ALIGNMENT_ID *=/ { gsub(/[[:space:]]/, "", $2); id = $2 } END { print id }')"
[[ "$id" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "ALIGNMENT_ID in App/Config.xcconfig or App/Local.xcconfig isn't a valid identifier." >&2; exit 1; }

swift build -c release --product AlignmentHub
swift build -c release --product AlignmentMCP
bin="$(swift build -c release --show-bin-path)"

app=".build/Alignment Hub.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
sed "s/\$(ALIGNMENT_ID)/$id/g" Mac/Info.plist > "$app/Contents/Info.plist"

# The phone's icon.
iconset=".build/AppIcon.iconset"
rm -rf "$iconset" && mkdir "$iconset"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=$([ $scale = 2 ] && echo "@2x" || true)
        sips -z $((size * scale)) $((size * scale)) App/Alignment/Assets.xcassets/AppIcon.appiconset/AppIcon.png \
            --out "$iconset/icon_${size}x${size}$suffix.png" >/dev/null
    done
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

cp "$bin/AlignmentHub" "$bin/AlignmentMCP" "$app/Contents/MacOS/"
# The Fitbit sign-in client, kept out of git. Without it, Connect asks for the file.
[ -f Mac/google-client.json ] && cp Mac/google-client.json "$app/Contents/Resources/"
codesign --force --options runtime --sign "$identity" --identifier "$id.mcp" "$app/Contents/MacOS/AlignmentMCP"
codesign --force --options runtime --sign "$identity" --entitlements Mac/AlignmentHub.entitlements "$app"
codesign --verify --strict --deep "$app"

if [ "${1:-}" = "--install" ]; then
    mkdir -p ~/Applications
    pkill -x AlignmentHub || true
    rm -rf ~/Applications/"Alignment Hub.app"
    ditto "$app" ~/Applications/"Alignment Hub.app"
    echo "Installed ~/Applications/Alignment Hub.app"
else
    echo "Built $app"
fi
