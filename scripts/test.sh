#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -L Settings || -L Settings/Contributor.conf ]] || ! printf '0\n' | cmp -s - Settings/Contributor.conf; then
    echo 'The shared contributor default must stay at 0.' >&2
    exit 1
fi
if command -v node >/dev/null; then
    for source in Resources/*.js; do node --check "$source"; done
    node --check "Shops/Orbit Arcade/packages/Orbit Relay/site/orbit.js"
    node --test Tests/Saves/conformance.cjs
fi
exec swift test "$@"
