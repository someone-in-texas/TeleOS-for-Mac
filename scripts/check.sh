#!/bin/bash
# Exercise the packaged debug app without activating it or talking to a pad.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/test.sh
CHECKS=1 CONFIGURATION=debug scripts/build.sh
app="build/TeleOS Checks.app/Contents/MacOS/TeleOS"
for check in --library --updates --navigation --gallery --developer --stats --modes --shortcuts --power --players --rumble --battery --sizes --solo --campaign --flight --race; do
    printf '\nChecking %s\n' "${check#--}"
    "$app" --smoke --offscreen "$check" "$@"
done

printf '\nChecking campaign saves across app launches\n'
pilot_store="$(uuidgen)"
trap '"$app" --smoke --offscreen --pilot-files cleanup "$pilot_store"' EXIT
for operation in write read; do
    "$app" --smoke --offscreen --pilot-files "$operation" "$pilot_store"
done
