#!/bin/bash
# Bootstrap a new checkout after the user reviews this file. Never reuse,
# reset or delete an existing directory. Updating has a separate workflow.
set -euo pipefail
sourceURL='https://github.com/someone-in-texas/TeleOS-for-Mac'
destination="${1:-$HOME/Games/TeleOS}"
if (( $# > 1 )) || [[ "$destination" != /* || "$destination" == *$'\n'* ]]; then
    printf 'Use /bin/bash install-from-github.sh [absolute path to a new folder]\n' >&2
    exit 64
fi
if [[ -e "$destination" || -L "$destination" ]]; then
    printf '%s already exists. Use Settings → Updates or choose a new, empty path.\n' "$destination" >&2
    exit 1
fi
if [[ "$(uname -s)" != Darwin ]] || ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
    echo 'Use macOS 14 or newer. Install the Command Line Tools with xcode-select --install first.' >&2
    exit 1
fi
printf 'Source    %s\nCheckout  %s\n' "$sourceURL" "$destination"
mkdir -p "$(dirname "$destination")"
mkdir "$destination"
# A user Git URL rewrite must not send this clone to a different host. GitHub
# CLI can supply an existing login for a private source. The helper and token
# never become part of the new checkout.
if ! /usr/bin/env -i HOME="$HOME" PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=https GIT_TERMINAL_PROMPT=0 \
        GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 \
        /usr/bin/git -c http.followRedirects=false -c core.hooksPath=/dev/null \
        -c 'credential.https://github.com.helper=!gh auth git-credential' \
        clone --template= --no-recurse-submodules -- "$sourceURL.git" "$destination"; then
    rmdir "$destination" 2>/dev/null || true
    echo 'GitHub could not supply the source. Check your network and access to this repository.' >&2
    exit 1
fi
cd "$destination"
if [[ ! -f docs/agent-install-instructions.md || ! -f scripts/install.sh ||
      -L Settings || -L Settings/Contributor.conf || -e Settings/Contributor.local.conf ||
      -L Settings/Contributor.local.conf ]] || ! printf '0\n' | cmp -s - Settings/Contributor.conf; then
    echo 'The checkout does not have the expected installer and safe defaults. No build was started.' >&2
    exit 1
fi
printf '\nReview %s/commit/%s\n' "$sourceURL" "$(/usr/bin/git rev-parse HEAD)"
printf 'Setup checks the official Comet Run repository for a compatible starter game. An offline copy is included.\n'
printf 'The build runs local code as your Mac user and installs TeleOS.app in ~/Applications.\n'
printf 'Only build a source you trust. Type INSTALL to continue or press Return to keep only the checkout. '
if ! IFS= read -r answer || [[ "$answer" != INSTALL ]]; then
    printf 'Kept the checkout at %s. No installation was started.\n' "$destination"
    exit 0
fi
/usr/bin/make install
printf 'Open TeleOS from Applications in your home folder or use the Desktop shortcut.\n'
