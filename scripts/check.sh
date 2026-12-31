#!/bin/bash
# Exercise the packaged debug app without activating it or talking to a pad.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/test.sh
# A player double checks fades deterministically. The decoder run never plays sound.
(
    audio="$(mktemp -d .build/audio-check.XXXXXXXX)"
    trap 'rm -f "$audio/fades" "$audio/decode"; rmdir "$audio"' EXIT
    xcrun swiftc -parse-as-library -D FAKE_AUDIO Tests/MenuAudioChecks.swift Sources/TeleOS/MenuAudio.swift -o "$audio/fades"
    "$audio/fades"
    xcrun swiftc -parse-as-library Tests/MenuAudioChecks.swift Sources/TeleOS/MenuAudio.swift -o "$audio/decode"
    "$audio/decode"
)
CHECKS=1 CONFIGURATION=debug scripts/build.sh
app="build/TeleOS Checks.app/Contents/MacOS/TeleOS"
printf '\nChecking offline shop catalogs\n'
"$app" --validate-shop --example
"$app" --validate-shop --gallery
"$app" --validate-shop "Shops/Game Gallery"
"$app" --validate-shop "Shops/Orbit Arcade/TeleOS-Shop.xml"
"$app" --validate-shop Tests/Fixtures/Shops/RemotePin
for fixture in BadFormat BadRepository ConflictingIDs EscapingAsset; do
    status=0
    "$app" --validate-shop "Tests/Fixtures/Shops/$fixture" || status=$?
    if [[ "$status" != 64 ]]; then
        printf 'Expected shop validation failure for %s, got %s\n' "$fixture" "$status" >&2
        exit 1
    fi
done
echo "PASS offline Gallery, example, unresolved source and four rejected catalogs"
for check in --library --updates --shops --console-log --navigation --settings --saves --gallery --developer --stats --modes --shortcuts --power --players --rumble --battery --sizes --solo --campaign --flight --race; do
    printf '\nChecking %s\n' "${check#--}"
    "$app" --smoke --offscreen "$check" "$@"
done

printf '\nChecking window close through shutdown\n'
"$app" --smoke --offscreen --power --window-close "$@"

printf '\nChecking campaign saves across app launches\n'
pilot_store="$(uuidgen)"
trap '"$app" --smoke --offscreen "$@" --pilot-files cleanup "$pilot_store"' EXIT
for operation in write read clean reopen cancel adopt repeat changed erase verify; do
    "$app" --smoke --offscreen "$@" --pilot-files "$operation" "$pilot_store"
done
