#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CHECKS=1 CONFIGURATION=debug scripts/build.sh
exec "build/TeleOS Checks.app/Contents/MacOS/TeleOS" --smoke "$@"
