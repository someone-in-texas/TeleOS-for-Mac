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
# Bundle only reviewed catalogs and their named assets. Never copy a shop
# workspace, subscription, nested Git folder or cache into a signed bundle.
gallery="Shops/Game Gallery"
folders=(Shops "$gallery" "$gallery/assets")
files=("$gallery"/{TeleOS-Shop.xml,NOTICE}
       "$gallery/assets"/{rings.webp,starlane.mp3,teleos.png}
       "$gallery/assets"/{soccer-breaker,lantern-isles,comet-run,splitstone,sustain}.webp
       "$gallery/assets"/sustain-{piano,station,motel,lake}.webp)
# Keep the offline fixture available to QA without adding an extra shop
# or example packages to installations, including ordinary debug builds.
if [[ "${CHECKS:-0}" == 1 ]]; then
    shop="Shops/Orbit Arcade"
    relay="$shop/packages/Orbit Relay"
    pad="$shop/packages/Orbit Pad"
    folders+=("$shop" "$shop/assets" "$shop/packages" "$relay" "$relay/site" "$pad")
    files+=("$shop/TeleOS-Shop.xml" "$shop/assets"/{sky.webp,orbit.png,moonglow.mp3}
            "$relay"/{cartridge.xml,cover.webp,orbit.jpg,relay.jpg}
            "$relay/site"/{index.html,orbit.js,orbit.css,sky.webp} "$pad"/{Controller.xml,pad.webp})
fi
for folder in "${folders[@]}"; do
    if [[ ! -d "$folder" || -L "$folder" ]]; then
        printf 'Check bundled shop folder %s\n' "$folder" >&2
        exit 1
    fi
    mkdir "$resources/$folder"
done
for file in "${files[@]}"; do
    if [[ ! -f "$file" || -L "$file" || "$(stat -f '%l' "$file")" != 1 ]]; then
        printf 'Check bundled shop file %s\n' "$file" >&2
        exit 1
    fi
    install -m 644 "$file" "$resources/$file"
done
if [[ "${CHECKS:-0}" == 1 ]]; then "$binary" --validate-shop "$resources/$shop"; fi
"$binary" --validate-shop "$resources/$gallery"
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
