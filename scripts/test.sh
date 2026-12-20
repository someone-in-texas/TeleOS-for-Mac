#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -L Settings || -L Settings/Contributor.conf ]] || ! printf '0\n' | cmp -s - Settings/Contributor.conf; then
    echo 'The shared contributor default must stay at 0.' >&2
    exit 1
fi
if command -v node >/dev/null; then
    node --check Resources/Bridge.js
    node --check "Shops/Orbit Arcade/packages/Orbit Relay/site/orbit.js"
    for source in Cartridges/CometRun/site/*.js; do node --check "$source"; done
    node --test Tests/CometRun/*.test.cjs
fi
exec swift test "$@"
