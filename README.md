# TeleOS Game Console

[Official website · teleos.games](https://teleos.games/)

Turn a Mac into a living-room console. Pick a game, play solo or with friends, and press Home to suspend and resume. Comet Run and two controller profiles are included. Open [Discover](#browse-shops) to browse free games in the [TeleOS Game Gallery](https://teleos.games/game-gallery/). See [what’s new in TeleOS 3.0.4](docs/releases/v3.0.4.md).

On Windows or Linux? Try the [TeleOS Universal development preview](https://github.com/someone-in-texas/TeleOS-Universal).

[**How to install**](#how-to-install) · [Make Your First Game](#make-your-first-game)

[![Watch Pass the controller on teleos.games](https://teleos.games/media/poster.jpg)](https://teleos.games/overview/)

**[Pass the controller](https://teleos.games/overview/)** · 2:55 · See TeleOS on Mac and the Universal development preview for Windows and Linux.

[Download in 1080p](https://teleos.games/media/overview.mp4) · [Transcript](docs/overview/Transcript.md) · [English captions](docs/overview/TeleOS.en.vtt)

**[Follow the compass](https://teleos.games/overview/release/)** · 1:21 · Move a pilot between computers and back up the Gallery.

[Download the trailer](https://teleos.games/media/launch.mp4) · [Transcript](docs/overview/Trailer.md) · [English captions](docs/overview/Trailer.en.vtt)

## How to install

Use macOS 14 or newer and a Swift 6 toolchain from Xcode or the Command Line Tools. Keep the checkout on your Mac for updates and your personal library. Only build a repository you trust. Its scripts run with your account’s permissions.

### Recommended · Paste this into Codex or Claude Code

> Clone https://github.com/someone-in-texas/TeleOS-for-Mac into a new folder on this Mac. Read docs/agent-install-instructions.md there and follow it with me to install and verify TeleOS.

<details>
<summary>Copy as one line</summary>

```text
Clone https://github.com/someone-in-texas/TeleOS-for-Mac into a new folder on this Mac. Read docs/agent-install-instructions.md there and follow it with me to install and verify TeleOS.
```

</details>

[Read the agent installation guide](docs/agent-install-instructions.md) · [Create your own game](docs/agent-game-instructions.md) · [How updates work](docs/UPDATES.md)

### Install by hand

Install the tools with `xcode-select --install` if needed. Choose a new checkout folder. If you already have one, see [Updates](#updates).

```sh
git clone https://github.com/someone-in-texas/TeleOS-for-Mac.git "$HOME/Games/TeleOS" &&
  cd "$HOME/Games/TeleOS" &&
  make install &&
  open "$HOME/Applications/TeleOS.app"
```

### Install with curl

Download and inspect [the installer](scripts/install-from-github.sh). Press `q` to leave the viewer. It clones into a new `~/Games/TeleOS` folder, shows the commit and waits for you to type `INSTALL` before running the build.

```sh
(
  set -euo pipefail
  file="$(mktemp -t teleos-install)"
  trap 'rm -f "$file"' EXIT
  curl --disable --proto '=https' -fsSL --max-redirs 0 \
    -H 'Accept: application/vnd.github.raw+json' \
    'https://api.github.com/repos/someone-in-texas/TeleOS-for-Mac/contents/scripts/install-from-github.sh?ref=main' \
    -o "$file"
  less "$file"
  /bin/bash "$file"
)
```

The installer checks the local signature and makes a Desktop shortcut when possible. To skip the shortcut use `DESKTOP_SHORTCUT=0 make install`. Local builds use ad hoc signing by default. Set `SIGN_IDENTITY` to use a signing identity. The installer does not notarize the app.

## Make Your First Game

Paste this prompt into Codex or Claude Code in your TeleOS checkout.

The [optional game-testing guide](docs/agent-game-testing.md) has a one-minute check for quick edits and a longer checklist for playtests. The [game creation guide](docs/agent-game-instructions.md) walks you through the design and playtests.

> Read AGENTS.md and docs/agent-game-instructions.md. Ask me about my idea, players and controls. Guide me from a small playable prototype to a tested, polished game in a new MyCartridges folder. Let me play and give feedback along the way.

<details>
<summary>Copy as one line</summary>

```text
Read AGENTS.md and docs/agent-game-instructions.md. Ask me about my idea, players and controls. Guide me from a small playable prototype to a tested, polished game in a new MyCartridges folder. Let me play and give feedback along the way.
```

</details>

The [optional tool check](docs/agent-game-instructions.md#get-the-mac-ready-together) helps you set up Blender, sound tools and browser tests when you want them. Game and controller work stays in the chosen project. Contributor mode is off in new downloads. [The agent instructions](AGENTS.md) explain how a contributor can opt in locally. This is an instruction for coding assistants, and the app never reads it.

![Comet Run on Home with a charging Mac at 68% beside the clock](docs/images/home.jpg)

## Updates

Open **Settings → Updates → Review updates**. On an official linked installation, **TeleOS checks** are on by default. Turn it off here if you prefer. **Game and controller checks** are off by default. When asked, choose **Yes** to check daily, **Not now** to wait for the next TeleOS upgrade or **No** to stop future prompts. Each check looks for updates on GitHub. Installing one always requires a separate decision.

Choose **Check Now** to check all eligible sources once. GitHub CLI access for private repositories is optional. A gold Home badge appears when an update is available. Choose one item to hide that version, mute future reminders or review the update. Muted items stay in Settings.

Open a game or controller in Updates to see what triggers an alert. Authors can choose [newer versions, published GitHub releases or every commit](docs/UPDATES.md#package-update-policies). With version alerts, a README edit stays quiet. The installation review shows any change to future alerts.

Console maintainers can end a commit message with [`TeleOS-Update: quiet`](docs/UPDATES.md) on its own line after a blank line. This skips a new reminder for that commit, regardless of which files changed. Earlier offers stay available.

Close any suspended game first. For [games from trusted shops](#install-with-a-controller), choose **Update** in Discover with your controller. For updates in **Settings**, use a mouse or keyboard in a normal window and review the exact GitHub address and commit. A TeleOS update asks again before building native code and restarting. The bundled controller profiles update with TeleOS. Independent projects follow their own GitHub origins, including forks. A shared folder can supply an optional `<repository>` URL. You can keep playing offline if a repository is unavailable.

![TeleOS checks on, game and controller checks off, with a sample game update after a manual check](docs/images/updates.jpg)

On first setup, TeleOS checks [Comet Run](https://github.com/someone-in-texas/Comet-Run-for-TeleOS) for a newer compatible release. If the check fails or you’re offline, it installs [5.1.0](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/tree/bdea7440bc73122929ba80ed659dadbc21ddc281) in `MyCartridges`. Updating TeleOS leaves an existing game in place. Check for later game versions in Discover or Updates. To uninstall, close the game and choose **Game Details → Remove from Library**. Your pilots stay in Save Data. You can reinstall from **Discover → Game Gallery**.

For manual updates, quit TeleOS and run the following commands in the original checkout after reviewing your origin and confirming you have no local edits. See [source checks and recovery](docs/UPDATES.md) before resolving local changes.

```sh
git remote get-url origin
git status --short
# Continue only after checking the address and working tree.
git pull --ff-only && make install && open "$HOME/Applications/TeleOS.app"
```

## Build options

TeleOS uses AppKit and SwiftUI for the console, GameController and IOKit for input, and an embedded WebKit view for each web game. Cartridges and developer logs run directly from disk.

* `make run` builds and opens `build/TeleOS.app` without installing it.
* `make portable` omits checkout links, developer paths and installation metadata. Personal files live under `~/Games/TeleOS`.
* `make test` runs unit tests. `make check` also exercises an isolated app. See [Testing](docs/TESTING.md).

## Play

Use a mouse, trackpad, keyboard or controller. The letter prompts follow the button labels on a Switch-style or Xbox-style pad. On a PlayStation pad, use the bottom button to select and the right button to go back.

| Action | Keyboard or mouse | Controller |
| --- | --- | --- |
| Choose a game or tool | Arrow keys, scroll or hover | D-pad or left stick |
| Play, resume or select | Click, Return or Space | A |
| Back | Escape | B |
| All Games | G, or Down twice from a cover then Return | Down twice from a cover then A |
| Game Details | I or right-click a cover | X |
| Mark as Unread | Game Details or right-click a cover | X, then Mark as Unread |
| Suspend or resume | ⌘H, ⌘ Return, Home key or the in-game Home button | Home or Menu + View |
| Hide TeleOS | ⇧⌘H | — |
| Close suspended game | I → Close Game, Delete or ⇧⌘W | X → Close Game, or Y |
| Controllers | C on Home or ⌘K | Controllers |
| Take screenshot | ⇧⌘S or Game → Take Screenshot | Capture |
| Gallery | V on Home or ⇧⌘G | Gallery |
| Developer Log | L on Home or ⌘L | X → Developer Log, or All Games → game → Developer Log |
| Play Stats | S on Home or ⌘Y | Play Stats |
| Discover | ⌘B or Game → Discover | Discover on Home |
| Settings | ⌘, | Settings |
| Power Off TeleOS | P or the power icon on Home | Up from a game cover, then A |
| Toggle full screen | ⌃⌘F, green window button or display button | Mouse or keyboard only |

Move the pointer near the top edge of a game to reveal **Home**. Escape stays available to the game. Press **⌘H** to suspend, then press it again on Home to resume. Hiding TeleOS or switching apps also suspends play. Return to TeleOS and choose **Resume Game** when ready.

On the suspended cover, press **X** or **I** for Game Details. **Close Game** sits directly below **Resume Game**. The prompt warns about unsaved progress and starts on **Cancel**.

TeleOS keeps one game in memory. You can read logs, inspect controllers or check your stats without losing the session. Starting another game asks before closing this one. Save in the game before closing it or quitting TeleOS.

Right-click the Dock icon to return Home, resume or choose a recent game.

### Keyboard & Mouse

Open **Settings → Keyboard & Mouse** to change Home / Resume, Hide TeleOS, Controllers, Discover, Settings or Toggle Full Screen. Click a shortcut or select it and press Return. Hold ⌘ and press a letter, number or punctuation key. You can add Shift, Option or Control. If the combination is in use, TeleOS shows the conflict and keeps the previous shortcut. Press Escape to cancel.

Use the delete button or press Delete while recording to clear a shortcut. Use the curved arrow beside a row to restore its default, or choose **Restore All Defaults**. Changes take effect in the menus immediately and stay on this Mac. **⌘ Return** and the physical **Home** key still work after clearing or changing Home / Resume. Text fields keep their editing keys.

![Keyboard & Mouse with six shortcuts and individual clear and restore buttons](docs/images/keyboard-mouse.jpg)

### Mac battery

The icon beside the Home clock shows Mac power. A plug means external power and a lightning bolt means charging. On battery, the indicator turns amber at **15%** and red below it. A desktop Mac shows a plug. Unavailable readings stay hidden.

At **14% or less**, a four-second warning appears without pausing play. Each new low percentage can trigger one warning. If a reading jumps from 14% to 9%, you see just the new 9% warning. Connecting to power clears Mac warnings, even when charging is paused. Controller warnings take turns with Mac warnings.

<img src="docs/images/mac-warning.png" width="454" alt="Mac battery low at 14% with a prompt to connect the Mac to power">

### All Games

Home shows up to 20 covers. With more games installed, a four-square **All Games** tile appears just before **Add Game**. It opens the list at game 20 in the current order. The bottom **All Games** button and **G** still start at the top. **Go To** or resuming a game farther down the list can temporarily put its cover in the last slot.

The list starts in **Home order**. Use Left and Right, the shoulder buttons or the arrows beside the sort label to change it. You can sort alphabetically, by earliest first play, by most recent play or release, or by the most time, days or supported players. Games with missing dates follow dated games. Ties keep shelf order. Sorting leaves Home and its recent games unchanged.

Select a title to **Play**, **Go To** its Home cover, read its **Developer Log** or open **Play Stats**. The stats card shows total time, active days, first and last recorded dates, and the day you spent the most time on that game. Multiple sessions on a day count together. A tie shows the more recent day. **View Calendar** opens that day with the game selected.

## Gallery

Press **Capture** on a controller or **⇧⌘S** while playing or browsing TeleOS. Each press saves the foreground game or TeleOS screen. TeleOS pauses capture in Discover and during software reviews. Home, All Games, Settings, Gallery and the developer log reader all record **TeleOS** and the screen name, even with a game selected or suspended. During play, screenshots identify the running game's ID, title and version when supplied. A confirmation appears after the file is saved.

![Five Comet Run screenshots and the TeleOS Home screen in Gallery](docs/images/gallery.jpg)

Choose **Gallery** on Home. Use the arrows, stick, mouse wheel or trackpad to move. Change pages with L and R, Page Up and Page Down or `[` and `]`. X or I cycles through newest, oldest, game, time of day, last saved and filter. Click a photo or press A or Return to view it. A short shutter chime plays when a screenshot saves successfully. **Settings → Sound → Menu sounds** controls the chime.

* Left and Right browse photos. Use **Hide controls** (Y or H) for a clean view. Click the image or press B or Escape to restore the controls.
* Choose **Filters** to preview Sepia, B&W, Wireframe, Neon Glow, Pixel, Twilight, Halftone or Instant. Switch between the source and preview with **Before / After** (X or I).
* Choose **Save a Copy** to write a new full-resolution PNG. B or Escape exits the preview without saving. The original stays untouched. You can apply another filter to a copy.

![Neon Glow on a four-pilot Comet Run race with Save a Copy selected](docs/images/photo-filters.jpg)

Local builds use `MyPhotos/` in the checkout. Portable builds use `~/Games/TeleOS/MyPhotos/`. Use the folder button in windowed Gallery to open it. Each PNG carries the capture time, time-zone offset, source, version, dimensions and TeleOS version. Copies retain that information and add the filter, save time and links to the source and original IDs. To back up or move photos, copy the PNGs. Refresh Gallery with ⌘R after changing files in Finder.

The library skips files without valid TeleOS metadata. No game can request a screenshot through the cartridge bridge. An open system sheet, a display transition or a game still loading can temporarily prevent capture.

## Controllers

The mouse and keyboard take priority on Home. While Player 1 is navigating, the other controllers see a **Switch to Player 1** hint. Pause for two seconds to let someone else navigate. Capture still works for every seat. In **Change Order**, press X on the controller you want to promote.

The [controller specification](CONTROLLER-SPEC.md) covers both macOS gamepad mappings and raw HID input. Use **Settings → Controllers → Import Controller…** in windowed mode with the keyboard or mouse. Choose **From GitHub** or select **Choose Local** for a folder or its `Controller.xml`. TeleOS validates the profile and copies just the XML. **Controller Types** lists the built-in and personal profiles, shows skipped entries and lets you refresh after edits.

[Controllers/](Controllers/) contains the bundled Switch Pro and Wireless HORIPAD profiles. `MyControllers/` holds personal profiles in a local build. A portable build uses `~/Games/TeleOS/MyControllers/`. [Example profiles](Examples/Controllers/) are available for developers.

Open **Controllers** to see up to four players. Wake a paired controller with a button. To pair a new one in windowed mode, select **Find Controllers** and put it in pairing mode. Use **Settings → Controllers → Bluetooth Settings** if macOS needs to complete pairing. **Paired Controllers** lists compatible Classic Bluetooth gamepads and can connect or disconnect them while preserving the pairing.

Select a player to test the buttons and sticks or set the player light. Hold B to finish the test. When a pad has no usable [Home button](https://developer.apple.com/documentation/gamecontroller/gcextendedgamepad/buttonhome), press Menu + View together.

TeleOS directly supports the original **Nintendo Switch Pro Controller** and the wireless HORIPAD (**Lic Pro Controller**) over Bluetooth. Two identical Pro Controllers get separate player numbers. The number of steady lights follows each pad’s seat, including after Change Order. Player 2 has two lavender indicators on screen.

Select **Disconnect Controller** to put just that pad to sleep. macOS may disconnect an idle Pro Controller even while it’s charging. Press a button to wake it. **Settings → Controllers → Restore lights on connect** applies the player number after pairing settles. While TeleOS is active, it checks the lights on each Pro Controller and corrects them if macOS changes them.

**Controllers** shows each reported battery level and marks charging pads in green. Switch controllers report up to four bars. Other controllers may report a percentage. If a discharging pad reaches one bar or less, or 10% or less on a percentage display, a four-second warning shows its player number and lights. Connecting a charger clears the warning when the pad reports charging. Unknown battery states never trigger an alert.

<img src="docs/images/battery-warning.png" width="454" alt="A temporary low battery warning identifies Player 2 by number and two lavender lights">

A small waveform and **Rumble** label identify pads that support vibration. You’ll feel a light tick as you move through a list and a softer tap as you browse covers. Only the controller you’re using responds. Turn off **Settings → Controllers → Menu haptics** to browse without vibration. Menu sounds and game rumble have separate controls.

Games can [check available strengths and play an effect](CARTRIDGE-SPEC.md#rumble) on a Pro Controller or a gamepad that exposes haptics through macOS. Home stops active vibration. The wireless HORIPAD has no rumble. Other extended gamepads use the controls, player numbers and lights exposed by macOS.

### Hand a game to someone else

Every game gets the first player slots up to its own declared limit. Solo games use **Player 1**. Other controllers stay connected and can still open Home. An extra button press or stick movement shows a brief hint with the player number and indicator lights.

<img src="docs/images/player-hint.png" width="454" alt="The Player 2 hint shows two lights and the path to Change Order">

1. Press **Home** on that controller while the hint is visible, or choose **Home → Controllers → Change Order**.
2. Press **X** on the controller you want as Player 1. You can also select a controller and a destination. An occupied number swaps the two players.
3. Return Home and resume. The new order applies to all games in this console session.

Disconnecting a pad leaves its number open. A returning controller can reclaim it when available. With four seats in use, an additional device waits for a vacancy.

## Power off

On Home, press **P** or click the power icon beside the clock, even in full screen. With a controller, press **Up** from a game cover, then **A**. TeleOS warns that it will try to disconnect supported controllers. **Cancel** is selected first. Press **Down**, then **A** to confirm. Press **B** to cancel.

Closing the window or choosing Quit also shows **Shutting down TeleOS**. Mouse and keyboard users skip the controller warning. If a game is open, TeleOS still asks before closing it because you could lose unsaved progress. You can also use **⌘Q**.

TeleOS asks each supported Bluetooth Switch Pro Controller and HORIPAD to sleep. For other compatible gamepads it requests a [Bluetooth disconnect](https://developer.apple.com/documentation/iobluetooth/iobluetoothdevice/closeconnection%28%29) when the paired Classic Bluetooth name and device class match. This preserves pairing. The console waits up to six seconds for disconnects and lets you know if a pad may need to be turned off manually. After a successful disconnect, the shutdown screen stays visible for another 1.8 seconds before TeleOS closes the game through its normal save hooks and quits. **The Mac stays on.**

## On a TV

![The TeleOS Game Gallery on a TV with two white concept controllers on a coffee table](docs/images/game-night.jpg)

In macOS Control Center, choose **Screen Mirroring**, select the AirPlay display and put TeleOS in full screen. Home scales to the window with room around the edges. **TV scaling** enlarges compatible game interfaces. Games can also manage their own resolution.

The controllers pictured here illustrate the design. Pair your own [supported controllers](#controllers) with the Mac. Use **Settings** for automatic full-screen startup, quieter music, menu sounds or reduced motion. The speaker at the top of Home toggles the music. Reduce Motion in TeleOS or macOS stops the stars, the light traveling along the rings and the soft changes in the aurora and clouds.

In full screen, **Add Game** lets you browse **Discover**. You can [install and update games with a controller](#install-with-a-controller) in a trusted shop. Switch back with the mouse or ⌃⌘F for manual imports, updates in Settings, pairing, **Show in Finder**, game file pickers and in-game downloads. Gallery, screenshot capture, in-game saving, wake, player lights, testing and Change Order work in either display mode.

## Games and logs

**[Comet Run](docs/COMET-RUN.md)** opens with the Starfall Circuit. Bank through a gold ring in First Light or take the headlights out on Moonwake’s fractured ice. In 5.1, rings flash blue as you pass through them. Pick a soundtrack on Flight Radio and race to the checkered line. Name one of six pilots and collect up to 42 stars across 14 courses. Endless and Daily Run use the same pilot files. For a quick race, choose **Fly now** or **Start together** with up to four players. The [game entry](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/site/index.html) also runs directly in a browser.

![A pilot flies through a gold ring in the sunset and earns a perfect pass](docs/images/comet-canyon.jpg)

### Local game repositories

Keep independent game checkouts in `MyCartridges/` at the root of this project. The console repository tracks only `.gitkeep` inside `MyCartridges/`, `MyControllers/`, `MyPhotos/` and `MyShops/`. Each game keeps its own history, dependencies and build. Run Git and game-specific commands inside the corresponding checkout.

[Lantern Isles](Examples/LanternIsles/cartridge.xml) is a sample manifest with a cover embedded in the XML. [Comet Run](https://github.com/someone-in-texas/Comet-Run-for-TeleOS) is the bundled, playable example.

A local build scans the immediate subfolders of `MyCartridges/` whenever you refresh the library. Use **All Games → Refresh Library** after adding or rebuilding a game. If you move the whole console checkout, run `make install` again to update the installed path. Use **Add Game → Add Manually… → Choose Local** to register a folder elsewhere on disk.

TeleOS reads the games from disk without rebuilding them or running browser servers. A link to the same checkout in `~/Games/TeleOS` produces just one cover. When you move a checkout on the same Mac, TeleOS automatically reuses its saves and play history as long as the cartridge ID stays the same. There is no need to export or import a save.

### Other games and developer logs

Select **Add Game** on Home or in All Games. A controller opens [Discover](#browse-shops) directly. With a mouse or keyboard, choose **Discover** to browse shops or **Add Manually…** to use a folder or GitHub address. In a normal window, **⌘O** opens the same choices.

For a manual import, choose **From GitHub** for a trusted repository with a ready-to-play `cartridge.xml` at its root. With **Choose Local**, select a trusted folder or its `cartridge.xml`. TeleOS remembers the local path. It also scans `~/Games/TeleOS` for a cartridge there or in each immediate subfolder. Use **All Games → Refresh Library** after moving or rebuilding a game. Removing a manually added game from the library preserves its files and saves.

Open **Developer Log** through Game Details or All Games to read the latest local HTML. For games without a log, All Games shows a disabled **No log** row. The Game menu and keyboard shortcut also respect availability. Press ⌘R or X to reload an open log. On a controller, Up and Down scroll, Left and Right move between links, A activates, and B goes back. Opening a log leaves play order and game time alone.

For the console’s own release notes, choose **Settings → Help & About → TeleOS Developer Log**. The page opens on the installed version and build. Press Up or Down to browse earlier versions, or use the shoulder buttons to skip five at a time. The notes work offline and in full screen. **Done**, B or Escape returns to the same Settings row.

[Read the cartridge specification](CARTRIDGE-SPEC.md) for covers, current developer logs, standalone browser support, controller limits and lifecycle hooks.

### New games and blue update dots

A soft gold glow pulses along each unplayed cover, inside the cyan selection ring. Reduce Motion keeps it steady. New games stay together in discovery order at the left of Home. After the first successful foreground launch, the cover joins your recent games. Reading a log or opening Details leaves the glow in place.

A glowing blue dot means a game has changed since the last time you played it, or someone marked it unread. Checking its details or reading its log leaves the dot in place. Play the updated game to clear it. A fresh game starts without a dot.

After a playtest, open **Game Details → Mark as Unread**, or right-click the cover and choose **Mark as Unread**. Agents can do this from the command line without opening a window. Replace the last argument with the installed cartridge ID.

```sh
"$HOME/Applications/TeleOS.app/Contents/MacOS/TeleOS" --mark-unread teleos.comet-run
```

Marking a game preserves its saves, play time and position on Home. See [Update badges](CARTRIDGE-SPEC.md#update-badges) for detection rules and the test workflow.

## Browse shops

Choose the **Discover** compass on Home or press **⌘B**, even during a game. TeleOS keeps the game suspended while you browse. You can also select **Add Game** on a controller to go straight to Discover.

The [TeleOS Game Gallery](https://github.com/someone-in-texas/TeleOS-Game-Gallery) is the **Official** shop. It features only free games from the TeleOS team and accepts no outside submissions. Browse the [full lineup](https://teleos.games/game-gallery/) without a purchase, account or age check. The included [Gallery 1.2.12](https://github.com/someone-in-texas/TeleOS-Game-Gallery/tree/1b7994e8e41a737829f1e857ecdd30cd6f380696) lists Comet Run and four more games. The covers and Sustain’s four screenshots are available offline from the first visit.

![Discover with the official TeleOS Game Gallery selected and notifications on](docs/images/shop-selector.jpg)

* **Choose a shop.** Move Left or Right through **My shops**. Press Up from a card or Right past the last card to reach the shop’s notification and read controls. Keep pressing Up or Right to reach the speaker when available, **Wishlist** and **Manage Shops**. Left or Down retraces those steps to the selected card.
* **Enter a shop.** Press A or Return on its card. Up and Down change collections. Left and Right pick a listing. Open a game to see its screenshots, supported players, developer notes and age or device recommendations when supplied. Use the shoulders or **[** and **]** to page through previews. B or Escape goes back one step. Home returns to the suspended game’s cover.
* **Reach the top buttons.** Press **Up** from the first shelf or the top row of available actions in a listing. Use **Left** or **Right** to choose a button and **A** to use it. Press **Down** or **B** to return to the same game or action. On the shelf, **X** toggles the heart and **Y** refreshes the shop. Press **Y** again to cancel.

![Lantern Isles details with captioned previews](docs/images/shop-details.jpg)

On a shelf or in details, press **X** or **I** to add or remove a favorite. Press it on the shop selector to open your **Wishlist**. A heart marks saved items. A new arrival means a listing appeared since your last visit. A new cover or a rearranged shelf leaves the marker alone.

New arrivals light up the stars on **Discover**. On a shop card, press **Up** then **A** to switch **Get notified about updates** off or on. It starts on for each shop. **Mark as unread** brings the stars back as a reminder, even with alerts off. Visit the shop or choose **Mark as read** to clear it.

![Private offline wishlist with games from the TeleOS Game Gallery](docs/images/wishlist.jpg)

Use **Y** or **M** on the selector, or click its speaker, to mute music for just that shop. **Settings → Sound → Home music** sets the overall level. The Gallery has its own theme, [Starlane](docs/ART.md#teleos-game-gallery). Reduce Motion stops the moving lights on the planet’s rings.

To add another shop, open **Discover → Manage Shops** in a normal window. Use **Add Shop** with a GitHub repository address, or choose **Local folder**. Check the owner, address and shop ID before accepting. **Trust this shop for game installs and updates** starts unchecked. Leave it off to review each source, or check it and read the warning before choosing **Trust Shop**. For a private repository, sign in separately and opt into GitHub CLI in **Settings → Updates**. Never enter credentials into a URL. You can remove the Gallery and add it back with its [repository address](https://github.com/someone-in-texas/TeleOS-Game-Gallery).

You can still view an installed game. Select **Play** or **Resume** to open your copy. When an update is available through the same source, review it before installing. If the new package needs a newer TeleOS, you can keep using your current copy. Choose **Settings → Updates** to upgrade TeleOS first. New arrivals in a shop are separate from software updates.

Use a keyboard or mouse in a normal window to manage sources or review downloads from shops you haven’t trusted. Close any suspended game first and wait for screenshots to finish saving. Check the exact repository, version, commit and access in the review. Local listings install a separate copy. Removing a subscription leaves installed games, profiles, saves and authoring folders alone.

Check the catalog version beside the refresh status. **⌘R** checks the selected shop. With **Settings → Shops → Automatic shop checks** enabled, TeleOS checks saved shops sooner after an upgrade, then resumes its daily checks on Home. Open a listing for its screenshots. The last verified catalog and cached previews remain available offline. See [updates and privacy](docs/UPDATES.md).

### Install with a controller

If a listing says **Source Change Pending**, choose **Review New Source** to compare repositories. You can return later and keep playing. An installed game needs a [second review to change its update source](docs/UPDATES.md#review-a-source-change).

The included **TeleOS Game Gallery is trusted by default**. You can install a game or take its next update without leaving full screen.

1. Close any suspended game. Open **Discover**, choose the shop and press **A** on a game.
2. Choose **Install** or **Update**. Check the title, version and network access. The selection starts on **Cancel**.
3. Press **Right**, then **A** on the same controller. Press **B** to back out. After installation choose **Play**, or find the game on Home.

To change your choice, use a keyboard or mouse in a normal window. Open **Settings → Shops → Manage Shops**, select the shop and choose **Untrust** or **Trust shop**. You can also reach Manage Shops from Discover. Untrusting a shop works offline. Removing and adding it again starts with the trust box clear.

**Choose carefully.** Anyone with a controller can install and update games that a trusted shop lists now or in the future. Games run code when opened and may use the internet. For a local shop, consider who can change its files. **About** shows the source before you decide. TeleOS still checks each download. A developer’s purchase, age or account step always needs a separate review.

For a narrower choice, use **Pad installs** on a verified GitHub shop and **Approve for Pad** on an individual pinned version. This also works for eligible controller profiles. Press **X** on that confirmation to inspect the sources. **Revoke approval** removes one grant and **Revoke pad** removes the shop’s individual grants. [See how the two permissions work](SHOP-SPEC.md#controller-installation).

### Make a shop catalog

Independent designers can publish their own shops and give away or sell their games. They handle purchases and account access outside TeleOS. A curator can supply descriptions, genres, optional cover art and captioned screenshots for a shop. These choices leave the installed game and its Home cover unchanged.

[Orbit Arcade](Shops/Orbit%20Arcade/TeleOS-Shop.xml) is an offline example with a small puzzle and a sample controller. It comes with the source checkout and the TeleOS Checks test app. To validate it with the installed app, run this from the checkout root.

```sh
"$HOME/Applications/TeleOS.app/Contents/MacOS/TeleOS" --validate-shop "Shops/Orbit Arcade"
```

The validator accepts a shop folder or its `TeleOS-Shop.xml`. It checks local packages and artwork, reports unchecked GitHub references and leaves your library alone. The [source and Checks builds](docs/TESTING.md#shop-catalogs) also accept `--validate-shop --example`.

Keep independent projects under `MyShops/Projects/` in the linked checkout or `~/Games/TeleOS/MyShops/Projects/` for a portable app. The [shop specification](SHOP-SPEC.md) explains collections, pins and developer-supplied details such as captioned screenshots, a recommended age and requirements.

## Play Stats and saves

![Play Stats calendar with illustrative test activity](docs/images/play-stats.jpg)

The calendar shows **time played per day and per game**. The example above uses test data. Select a date for details. The list includes only games with time recorded in the selected period. Use the game filter and switch between day, month and all-time totals.

| Action | Keyboard | Controller |
| --- | --- | --- |
| Move by day or week | Arrows | D-pad or stick |
| Previous or next month | [ or ] | L or R |
| Change game filter | I | X |
| Change period | Return | A from a date, then Left or Right |
| Today | T | Y |

With a controller, use the D-pad or stick to move around the calendar. Press **A** to move to the totals on the right. **Left** and **Right** switch between Day, Month and All Time. Press **Down** or **A** to enter the game list, then **Up** and **Down** to scroll. Press **A** on a game to filter, then **A** again to clear the filter. **B** returns to the selected date. Press **B** again to leave Play Stats.

Time starts when a game loads and includes its own title screen and menus. TeleOS stops counting when you suspend, leave the app or open a native sheet. Counts are saved locally by calendar day. Existing saves do not add play time retroactively.

**Settings → Save Data** shows game sizes, screenshots grouped by game and compatible saves. In **All Saves**, select a title to see its files and history. You can also start from **Game Details → Save Data**. Browse with a controller. To back up, import, restore or delete data, use a keyboard or mouse in a normal window.

[Universal Saves](docs/SAVE-DATA.md) lets you carry progress between compatible games on Mac and Universal. Comet Run includes six pilot slots. Use **Back Up All Saves** before switching computers. A Lantern Isles backup can include private calendar dates. Export individual journeys to leave those dates behind. Gallery exports are separate.

Games without Universal Saves can still use their private WebKit storage. Keep each cartridge ID stable. Browser saves, play stats and device preferences stay separate. For a new game, start with the [save authoring guide](docs/SAVE-AUTHORING.md).

## More

Maintaining the website too? Set an [optional local site path](docs/website-review.md) for an agent to check the guides and screenshots when changing TeleOS.

[Cartridge specification](CARTRIDGE-SPEC.md) · [Controller specification](CONTROLLER-SPEC.md) · [Shop specification](SHOP-SPEC.md) · [Tests and hardware checks](docs/TESTING.md) · [Artwork and music](docs/ART.md)

## License

The code, examples and documentation text use the [MIT license](LICENSE). See the [media notice](NOTICE) for the TeleOS logo, artwork, game graphics, music, sound effects and video.

<sub>Selling a game or a device with TeleOS preinstalled? See [Commercial use](COMMERCIAL-USE.md).</sub>
