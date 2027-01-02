# Help someone install TeleOS on a Mac

For Codex, Claude Code and other local agents. Speak plainly. Explain what you installed, where it lives and how to open it. A first install should leave the user with a working game on Home.

## Choose the edition

Check the OS and CPU of the desktop the player will use. On macOS use this Mac project by default. On Windows or Linux, follow the [TeleOS Universal setup guide](https://github.com/someone-in-texas/TeleOS-Universal/blob/main/docs/agent-install-instructions.md) in the selected Universal checkout. In a remote shell or WSL, confirm which computer will run the console before choosing tools.

Playing or making games needs one console edition. Platform maintains shared specifications and compatibility tests. Leave Platform, the website, the Game Gallery source and the other edition out of an ordinary setup. Preserve existing checkouts, games, saves, libraries and contributor settings.

## Establish the source and task

1. Read [AGENTS.md](../AGENTS.md). Keep contributor mode **off** for normal installs. Never change it to install, play, make games, import controllers or receive updates. The user’s request to install TeleOS covers a build of the trusted source. It does not authorize edits to the source, unrelated projects or publishing.
2. Use the GitHub repository the user selected. If it is already cloned, verify the top-level folder, origin, branch, checkout status and revision. Do not clone inside an existing checkout or overwrite a folder. If you need a path, suggest `~/Games/TeleOS` when it is free. A fork should keep its own origin. Verify the owner with the user if the address differs from their request.
3. Show the HTTPS GitHub URL and commit you will build. Review `Package.swift` and the build and install scripts before executing them. Tell the user that source builds run as their Mac account. Ask for a trust decision if the repository or scripts are unfamiliar or unexpectedly changed. Keep credentials out of prompts, logs and remote URLs. A private repository may require the owner's invitation and a local GitHub login.
4. Check for an existing installation at `~/Applications/TeleOS.app`, an active game, a checkout linked by `Contents/Resources/LocalCartridges.txt`, or an existing personal library. Preserve those files. Reuse the intended checkout for updates. If the user is moving to a different source, agree on how to keep their games, mappings and photos available first. Never force quit.

## Build, verify and open

Use macOS 14 or newer. Check `sw_vers -productVersion`, `xcode-select -p`, `xcrun swift --version` and `git --version`. Use Swift 6 from Xcode or the Command Line Tools. If the tools are missing, explain the macOS installation dialog, run `xcode-select --install` with the user's agreement, and recheck when installation finishes. Building the console needs no Node packages, Blender, developer account, API key or administrator install.

Tell the player that setup checks the [public Comet Run repository](https://github.com/someone-in-texas/Comet-Run-for-TeleOS) once for a compatible version, without credentials. An offline package is included. For an offline install use `TELEOS_OFFLINE=1 make install`. Keep existing game folders and the hidden setup marker. Never reset the marker to force a reinstall. Use Game Gallery when a player asks to restore the game. A previous app containing a legacy library stays in the recovery directory printed by the installer.

From the repository root, after any running copy has been saved and closed, run the following commands. Check each exit status.

```sh
make install
app="$HOME/Applications/TeleOS.app"
codesign --verify --strict "$app"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
open "$app"
```

Confirm the reported version matches `Resources/Info.plist`. Verify the signed app links to the correct local library. For a standard GitHub checkout check that `Contents/Resources/Repository.json` records the expected origin, branch and commit. These links are private to the installation. Share the source or a reviewed portable build instead of copying the linked app to another person.

Check Home and the Comet Run cover if the user has a graphical session. Avoid starting a run in their save, taking a screenshot or changing audio preferences without a request. If a Desktop shortcut was unwanted, use `DESKTOP_SHORTCUT=0 make install` from the start. The Dock menu offers **Options → Keep in Dock**. Explain that the locally built app is normally ad hoc signed. Do not turn off Gatekeeper or delete quarantine flags as a workaround.

## A useful first minute

* Show how to play with arrows and Return or a paired controller, suspend or resume with **⌘H** or **⌘ Return**, close a suspended game with **Delete**, and switch players under **Controllers → Change Order**. **⇧⌘H** hides TeleOS. Customize shortcuts in **Settings → Keyboard & Mouse**. In **Comet Run**, try a quick race or the Starting Grid with friends. Campaign has six named pilot slots.
* Show **Settings → Save Data**. Offer a backup before an update. Let the player choose the destination and approve any import, replacement or deletion in a window. Keep save files, calendar dates and screenshots private. See [backups and transfers](SAVE-DATA.md).
* Explain that the user can play offline. **Settings → Updates → Review updates → Check Now** checks GitHub. Explain that **TeleOS checks** are on by default for official linked copies. **Game and controller checks** are off by default, with a choice of **Yes**, **Not now** or **No**. Leave the invitation to the player. Preserve existing preferences. GitHub CLI access for private repositories and automatic shop checks are separate choices. A gold badge is an available update. A blue cover dot means the installed game has changed since it was played.
* Show the **Discover** compass on Home or press **⌘B**. A controller opens Discover directly from **Add Game**. With the mouse or keyboard, **Add Game** offers **Discover** or **Add Manually…**. The official TeleOS Game Gallery has free games from the TeleOS team. The bundled covers and four Sustain screenshots are available offline. The included Gallery is trusted by default. Players can install and update games by controller in Discover or choose **Settings → Manage Shops → Untrust**.
* For a trusted local package or GitHub address, use **Add Game → Add Manually…** or **Settings → Controllers → Import Controller** with a keyboard or mouse in windowed mode. Show how to review the owner, exact source and requested access. Shared games can keep working even without repository access. See [Updates](UPDATES.md).
* Keep independent games, controllers and screenshots in `MyCartridges/`, `MyControllers/` and `MyPhotos/`. Preserve stable cartridge IDs and the WebKit save store. Never put a game inside the app bundle. Refresh **All Games** or **Controller Types** after editing a project. No TeleOS rebuild is needed.
* Preserve `MyShops/` and any independent repositories inside it. Keep shop projects and subscriptions separate. The installed app includes only the official Gallery. The build checks it offline. Use `--validate-shop --gallery` for troubleshooting. The [Orbit Arcade example](../SHOP-SPEC.md#try-it-on-a-mac) and `--validate-shop --example` are available in the source tree and the Checks app. An install needs no personal shop validation.
* Leave automatic checks, GitHub CLI access, shop trust and [individual controller approvals](../README.md#install-with-a-controller) to the player. Never approve a download while verifying the console.
* When the user wants to make a game, follow [the interactive game guide](agent-game-instructions.md), check their tools and offer to install Blender from the command line if missing. Skip optional development setup for people who only want to play. For a custom controller start with [the mapping spec](../CONTROLLER-SPEC.md). Keep both activities separate from the install.

## Troubleshooting and later updates

* **Private or missing source** — confirm owner, invitation and the active account with `gh auth status --hostname github.com`. Never print tokens. For an invited account, let the user complete `gh auth login --hostname github.com` in their own terminal. An unavailable repository need not interrupt local play.
* **Build failed** — inspect the first compiler error, selected toolchain and free space. A partial build should leave the installed app available. Prefer an isolated Swift scratch build for diagnosis. Do not reset the working tree, clean untracked files or edit the console to make an install succeed.
* **Installer refused a destination** — inspect the bundle ID, ownership, running app and any existing shortcut. Keep unrelated files. If Desktop access is unavailable, skip the shortcut. Avoid `sudo`.
* **Game missing** — check the library path, exact `cartridge.xml` spelling, case-sensitive paths, unique ID and the built HTML entry. A source-only game may need a separate, trusted build inside its own project. Read its instructions first.
* **Existing checkout** — prefer **Settings → Updates**. For a requested manual update, review the GitHub origin and incoming changes with the user, check that the correct branch and tracking branch are clean, and use `git pull --ff-only` followed by the install and verification steps above. Preserve edits and stop on divergence. Keep a recovery copy before replacing a customized app. Check the [recovery notes](UPDATES.md).
* **Further diagnostics** — [Testing](TESTING.md) explains isolated checks. Check for existing servers before tests and leave no new ones running. TeleOS itself reads files directly.

Finish with the installed version, the app and checkout locations, verification results and any setup the user still needs to finish. Avoid sharing their absolute paths or account details in public messages.
