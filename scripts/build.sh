#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config="${CONFIGURATION:-release}"
swift build -c "$config"
binary="$(swift build -c "$config" --show-bin-path)/TeleOS"
app="$PWD/build/TeleOS.app"
if [[ "${CHECKS:-0}" == 1 ]]; then app="$PWD/build/TeleOS Checks.app"; fi
stage="$(mktemp -d "$PWD/.build/package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
contents="$stage/TeleOS.app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources" build
install -m 755 "$binary" "$contents/MacOS/TeleOS"
# The linker leaves absolute object paths in the Mach-O debug map. Strip
# the packaged release before signing. Keep SwiftPM’s copy for debugging.
if [[ "$config" == release ]]; then
    if /usr/bin/codesign -d "$contents/MacOS/TeleOS" 2>/dev/null; then
        /usr/bin/codesign --remove-signature "$contents/MacOS/TeleOS"
    fi
    /usr/bin/xcrun strip -S "$contents/MacOS/TeleOS"
    if LC_ALL=C /usr/bin/grep -aFq -- "$PWD/" "$contents/MacOS/TeleOS"; then
        echo 'The release executable still contains a local checkout path.' >&2
        exit 1
    fi
fi
cp Resources/Info.plist "$contents/"
if [[ "${CHECKS:-0}" == 1 ]]; then
    plutil -replace CFBundleIdentifier -string com.someoneintexas.TeleOS.Checks "$contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "TeleOS Checks" "$contents/Info.plist"
fi
cp Resources/*.js Resources/*.png "$resources/"
if [[ -f Resources/TeleOS.icns ]]; then cp Resources/TeleOS.icns "$resources/"; fi
cp -R Resources/Audio "$resources/"
cp -R Cartridges "$resources/"
cp -R Controllers "$resources/"
find "$contents" -name .DS_Store -delete
# Point at the local library, keeping its repositories out of the signed app.
if [[ "${PORTABLE:-0}" != "1" ]]; then
    printf '%s\n' "$PWD/MyCartridges" > "$resources/LocalCartridges.txt"
    if ! "$binary" --source-info "$PWD" > "$resources/Repository.json"; then
        rm -f "$resources/Repository.json"
    fi
fi
plutil -lint "$contents/Info.plist"
/usr/bin/codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$stage/TeleOS.app"
/usr/bin/codesign --verify --strict "$stage/TeleOS.app"
if [[ -d "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$stage/TeleOS.app" "$app"
printf 'Built %s\n' "$app"
