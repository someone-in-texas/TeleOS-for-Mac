#!/bin/bash
# Install within the current user's home. The shortcut follows subsequent upgrades.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh
there="${TELEOS_APPLICATIONS:-$HOME/Applications}"
desktop="${TELEOS_DESKTOP:-$HOME/Desktop}"
app="$there/TeleOS.app"
shortcut="$desktop/TeleOS.app"
id="com.someoneintexas.TeleOS"
if [[ -e "$app" || -L "$app" ]]; then
    if [[ -L "$app" || ! -d "$app" || "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null || true)" != "$id" ]]; then
        printf 'An unrelated item already exists at %s. Leaving it untouched.\n' "$app" >&2
        exit 1
    fi
    if pgrep -fx "$app/Contents/MacOS/TeleOS( .*)?" > /dev/null; then
        echo "Quit the installed TeleOS before updating it." >&2
        exit 1
    fi
fi
mkdir -p "$there"
staging="$(mktemp -d "$there/.teleos-install.XXXXXX")"
cleanup() {
    if [[ -d "$staging/previous.app" && ! -e "$app" ]]; then
        mv "$staging/previous.app" "$app" || return
    fi
    rm -rf "$staging"
}
trap cleanup EXIT
ditto build/TeleOS.app "$staging/TeleOS.app"
codesign --verify --strict "$staging/TeleOS.app"
# Prepare the new game before replacing the old signed app. A previous
# bundle is read-only, including any extra games from a custom build.
"$staging/TeleOS.app/Contents/MacOS/TeleOS" --install-games "$app/Contents/Resources"
if [[ -d "$app" ]]; then mv "$app" "$staging/previous.app"; fi
# Keep the old signed copy on the first migration, including conflicts,
# edited projects and games newer versions can no longer read.
if [[ -e "$staging/previous.app/Contents/Resources/Cartridges" ]]; then
    recovery="$(mktemp -d "$there/.TeleOS-Recovery.XXXXXX")"
    mv "$staging/previous.app" "$recovery/Previous.app"
    if ! mv "$staging/TeleOS.app" "$app"; then
        mv "$recovery/Previous.app" "$app"
        exit 1
    fi
    printf 'Kept the previous app and its original games in %s\n' "$recovery"
else
    mv "$staging/TeleOS.app" "$app"
fi
printf 'Installed %s\n' "$app"
if [[ "${DESKTOP_SHORTCUT:-1}" == 1 ]]; then
    if [[ -L "$shortcut" && "$(readlink "$shortcut")" == "$app" ]]; then
        printf 'Desktop shortcut is up to date.\n'
    elif [[ -e "$shortcut" || -L "$shortcut" ]]; then
        printf 'Existing Desktop item kept at %s\n' "$shortcut" >&2
    elif [[ -d "$desktop" ]] && ln -s "$app" "$shortcut"; then
        printf 'Created %s\n' "$shortcut"
    else
        printf 'Desktop unavailable. The app is installed at %s\n' "$app" >&2
    fi
fi
