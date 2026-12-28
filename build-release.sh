#!/bin/bash
# Build an Apple Silicon release with the macOS SDK and Swift compiler.
# Optional inputs: VERSION, BUILD_NUMBER, BUNDLE_ID and CODESIGN_IDENTITY.
# BUNDLE_ID overrides are for local builds. Signing is ad hoc by default.
set -euo pipefail
cd "$(dirname "$0")"

production_id='io.github.harrychen501-debug.Garmean'
bundle_id="${BUNDLE_ID:-$production_id}"
version="${VERSION:-1.0.0}"
build_number="${BUILD_NUMBER:-1}"
identity="${CODESIGN_IDENTITY:--}"
archive='Garmean-macOS-arm64.zip'

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$(uname -s)" == Darwin ]] || fail 'Garmean requires macOS and Xcode Command Line Tools.'
[[ "$bundle_id" =~ ^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$ ]] || fail 'Invalid BUNDLE_ID.'
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || fail 'Use VERSION=x.y.z.'
[[ "$build_number" =~ ^[1-9][0-9]*$ ]] || fail 'BUILD_NUMBER must be a positive integer.'
for asset in AppIcon.icns LICENSE en.json Info-Garmean.plist; do
    [[ -s "$asset" ]] || fail "Missing required file: $asset"
done
[[ ! -L dist ]] || fail 'dist must be a local build directory.'
mkdir -p dist
staging="$(mktemp -d "$PWD/dist/.garmean.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Garmean.app"
plist="$app/Contents/Info.plist"
resources="$app/Contents/Resources"
binary="$app/Contents/MacOS/Garmean"
mkdir -p "$app/Contents/MacOS" "$resources"
cp Info-Garmean.plist "$plist"
plutil -replace CFBundleIdentifier -string "$bundle_id" "$plist"
plutil -replace CFBundleShortVersionString -string "$version" "$plist"
plutil -replace CFBundleVersion -string "$build_number" "$plist"
if [[ "$bundle_id" != "$production_id" ]]; then
    plutil -replace WristBeamDevelopmentBuild -bool YES "$plist"
fi
plutil -lint "$plist"
mkdir -p "$resources/Localization"
cp AppIcon.icns LICENSE "$resources/"
cp en.json "$resources/Localization/en.json"
mkdir -p "$resources/en.lproj" "$resources/zh-Hans.lproj"
cat > "$resources/en.lproj/InfoPlist.strings" <<'EN'
"NSBluetoothAlwaysUsageDescription" = "Connect to your Garmin band or watch to receive live readings and health and activity files.";
"NSBluetoothPeripheralUsageDescription" = "Connect to your Garmin band or watch to receive live readings and health and activity files.";
"NSLocationUsageDescription" = "Use your location to provide local weather to your wearable when you choose the current location.";
"NSLocationWhenInUseUsageDescription" = "Use your location to provide local weather to your wearable when you choose the current location.";
EN
cat > "$resources/zh-Hans.lproj/InfoPlist.strings" <<'ZH'
"NSBluetoothAlwaysUsageDescription" = "通过蓝牙连接你的 Garmin 手环或手表，读取实时指标和运动健康文件。";
"NSBluetoothPeripheralUsageDescription" = "通过蓝牙连接你的 Garmin 手环或手表，读取实时指标和运动健康文件。";
"NSLocationUsageDescription" = "选择使用当前位置时，为穿戴设备提供当地天气。";
"NSLocationWhenInUseUsageDescription" = "选择使用当前位置时，为穿戴设备提供当地天气。";
ZH
plutil -lint "$resources/en.lproj/InfoPlist.strings" "$resources/zh-Hans.lproj/InfoPlist.strings"

shopt -s nullglob
sources=(./*.swift)
shopt -u nullglob
[[ ${#sources[@]} -gt 0 ]] || fail 'No Swift sources found.'
xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target arm64-apple-macosx14.0 -swift-version 5 -parse-as-library -module-name Garmean \
    -module-cache-path "$PWD/.cache-swift" -j 4 \
    "${sources[@]}" -o "$binary"
xcrun lipo "$binary" -verify_arch arm64
if [[ "$identity" == '-' ]]; then
    codesign --force --sign - --timestamp=none "$app"
else
    codesign --force --sign "$identity" --options runtime --timestamp "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"

(
    cd "$staging"
    COPYFILE_DISABLE=1 /usr/bin/zip -qrX "$archive" Garmean.app
    shasum -a 256 "$archive" > "$archive.sha256"
    shasum -a 256 -c "$archive.sha256"
)
# Preserve the previous build until every build and verification step succeeds.
if [[ -e dist/Garmean.app || -L dist/Garmean.app ]]; then
    mv dist/Garmean.app "$staging/previous.app"
fi
mv "$app" "$staging/$archive" "$staging/$archive.sha256" dist/
printf 'Built Garmean %s (%s) for %s\n' "$version" "$build_number" "$bundle_id"
printf '%s\n' dist/Garmean.app "dist/$archive" "dist/$archive.sha256"
