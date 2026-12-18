#!/bin/bash
# Optional game-authoring inventory. Run from the chosen game's directory.
# Report availability only. Do not run project code or contact package managers.
set -eu

report_tool() {
    local label="$1" candidate
    shift
    for candidate in "$@"; do
        if [[ "$candidate" == */* ]]; then
            [[ -x "$candidate" && ! -d "$candidate" ]] || continue
        else
            command -v "$candidate" >/dev/null 2>&1 || continue
        fi
        printf '%-24s found\n' "$label"
        return
    done
    printf '%-24s not detected\n' "$label"
}

printf 'Play and local development\n'
report_tool TeleOS "$HOME/Applications/TeleOS.app/Contents/MacOS/TeleOS" /Applications/TeleOS.app/Contents/MacOS/TeleOS
if /usr/bin/xcode-select -p >/dev/null 2>&1; then
    report_tool Git git
else
    printf '%-24s not detected\n' "Command Line Tools"
fi
report_tool Homebrew brew /opt/homebrew/bin/brew /usr/local/bin/brew
printf '\nOptional tools for creating and testing games\n'
report_tool Blender blender /Applications/Blender.app/Contents/MacOS/Blender "$HOME/Applications/Blender.app/Contents/MacOS/Blender"
report_tool FFmpeg ffmpeg
report_tool "WebP encoder" cwebp
report_tool Node node
report_tool npm npm
report_tool "Playwright (project)" ./node_modules/.bin/playwright
report_tool "GitHub CLI" gh
printf '\nNo tools were installed or updated.\n'
