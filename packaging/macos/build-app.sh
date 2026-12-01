#!/bin/bash
# Build a .app bundle for macOS. Prints the absolute path of the bundle on
# stdout; all progress/rebuild output goes to stderr so a caller can capture
# the path with `bundle=$(bash packaging/macos/build-app.sh)`.
set -euo pipefail

cd "$(dirname "$0")/../.."

if [[ $(uname -s) != Darwin ]]; then
    echo "Build the app on macOS with Xcode Command Line Tools installed." >&2
    exit 1
fi

app_name="Stream Tube"
bundle_id=io.github.avaneesh-inamdar.StreamTube
url_scheme=streamtube

cargo build --release --locked >&2
metadata=$(cargo metadata --format-version 1 --no-deps --locked)
version=$(printf '%s' "$metadata" | plutil -extract packages.0.version raw -o - -)
target_dir=$(printf '%s' "$metadata" | plutil -extract target_directory raw -o - -)
binary="$target_dir/release/streamtube"

arch=$(uname -m)

# The binary's minimum OS version becomes the bundle's LSMinimumSystemVersion,
# so the app never claims to run on a system it can't. `vtool` is not available
# on every runner (and its output format has changed), so fall back to the
# lowest version that can run this architecture, then to the SDK version.
minimum_system=""
if vtool=$(xcrun --find vtool 2>/dev/null) && [[ -n $vtool ]]; then
    minimum_system=$("$vtool" -show-build "$binary" 2>/dev/null | awk '$1 == "minos" { print $2; exit }')
fi
if [[ -z $minimum_system ]]; then
    minimum_system=$(xcrun --show-sdk-version 2>/dev/null || true)
fi
if [[ -z $minimum_system ]]; then
    # Apple Silicon requires macOS 11; the last Intel Macs shipped with 10.15.
    if [[ $arch == arm64 ]]; then
        minimum_system=11.0
    else
        minimum_system=10.15
    fi
fi
echo "LSMinimumSystemVersion: $minimum_system" >&2
output_root="${1:-$PWD/dist/macos.noindex}"
mkdir -p "$output_root"
output_root=$(cd "$output_root" && pwd -P)
output=$(mktemp -d "$output_root/StreamTube-$version-$arch.XXXXXXXX")
app="$output/$app_name.app"
iconset="$output/StreamTube.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
install -m 755 "$binary" "$app/Contents/MacOS/streamtube"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE"

for size in 16 32 128 256; do
    sips -z "$size" "$size" assets/logo.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" assets/logo.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/StreamTube.icns"
rm -r "$iconset"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>streamtube</string>
    <key>CFBundleIconFile</key>
    <string>StreamTube.icns</string>
    <key>CFBundleIdentifier</key>
    <string>$bundle_id</string>
    <key>CFBundleName</key>
    <string>$app_name</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${version%%-*}</string>
    <key>CFBundleVersion</key>
    <string>${version%%-*}</string>
    <key>LSMinimumSystemVersion</key>
    <string>$minimum_system</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.entertainment</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleURLName</key>
            <string>io.github.avaneesh-inamdar.StreamTube.link</string>
            <key>CFBundleURLSchemes</key>
            <array><string>$url_scheme</string></array>
        </dict>
    </array>
</dict>
</plist>
EOF

plutil -lint "$app/Contents/Info.plist" >&2
# Ad-hoc signing is enough for an unnotarised app distributed as a zip.
codesign --force --sign - "$app" >&2
codesign --verify --strict "$app"
printf '%s\n' "$app"
