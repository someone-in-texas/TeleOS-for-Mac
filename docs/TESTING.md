# Testing TeleOS

## Repeatable checks

Run commands at the repository root. App checks need a macOS login session and WebKit. A test build has its own bundle identifier, a temporary preferences domain and disposable game stores. It uses simulated controllers with the real native input router. It skips physical discovery, hardware commands, `~/Games/TeleOS` and Home audio. In local builds it reads available independent cartridges from `MyCartridges/`. Profile imports and photo writes use a disposable directory under `.build/`. A test run cannot play into an installed game's saves or add to its Play Stats.

| Command | Checks |
| --- | --- |
| `make test` | Swift Testing plus JavaScript syntax checks and save conformance tests when Node is installed |
| `make check` | Unit tests, packaged offscreen scenarios and the campaign save test across two app launches |
| `make previews` | The same suite with app and web view captures in `.build/previews/` |
| `make fullscreen` | Enter and exit a real macOS full-screen Space. Leave the test app in the foreground during the transition |
| `make smoke` | Foreground native Home, log, game and pause checks with the normal WebKit clock |
| `make sizes` | Window size checks, including a 3840 × 2160 backing surface |

To repeat just one isolated run, use `scripts/smoke.sh --offscreen --players`, for example. Append `--quick` to skip exported preview images. The controller and gallery scenarios still save and inspect real screenshots in temporary storage. The offscreen runner uses a display clock and visibility override only in the debug game view so frames advance behind other windows. The foreground runner uses normal display scheduling.

| Option | Coverage |
| --- | --- |
| `--library` | Check both bundled profiles, folder and file import, duplicate rejection, refresh, controller and full-screen restrictions, capture through custom profiles, all eight sorts, game actions, peak day, resume, X-button Close Game confirmation, 20 and 21 covers, both All Games shortcuts and Go To beyond Home |
| `--navigation` | Save a Neon copy, leave, capture and reopen Gallery. Check the cursor and painted border on each card, wheel scrolling, paging, shutter success and failure, Player 1 priority and desktop overrides |
| `--gallery` | Capture with both Switch report formats, the Game menu and ⇧⌘S. Check key repeat, simultaneous players, the native fallback, WebGL 2 when available, and foreground metadata during play and suspension. Exercise paging, six sorts, before and after, cancel, copy, reopening and resume |
| `--capture-game <id> …` | Inspect a title frame for each listed local cartridge. Use an isolated game store, check for a nonblank PNG and verify the running version |
| `--developer` | Open Comet Run as an ordinary local file with no bridge. Try Add Game and a cartridge without a log, add a log and refresh, mark unread, reload edited HTML, follow a play link, check TV scaling, windowed-only controls, cooperative suspension, TeleOS release notes, update a suspended game, check close hooks and removal |
| `--stats` | Empty history, a populated calendar, Day, Month, All time, controller focus, scrolling a long ranking, filtering by game, Today and returning to the selected date |
| `--saves` | Managed files, a cartridge-defined transfer in WebKit, recovery from a backup, canceling on page two, approval and a cold reopen. Add `--transfer-only` for just the transfer scenario. |
| `--modes` | Focus All Games with repeated Down presses, open with A or Return, restore the previous shortcut, simulate display transitions, try controller activation of a previously focused display button, verify Command-O, library and Finder availability, suspended file controls and live button testing |
| `--source-moves` | Review an unrelated synthetic game on a controller. Check the Sources action, native details, held input, device changes, desktop acknowledgement, revocation and persistence without downloading software. |
| `--console-log` | Open the dedicated TeleOS Developer Log, browse earlier builds, reach both ends and return to the original Settings row. |
| `--shops` | Enter Discover from Add Game, navigate shops and top controls, check the offline Gallery, wishlist, trusted game installs, updates and individual controller approvals, resume the same WebKit document, cancel then accept a local installation, launch it, recover from a broken refresh and remove the subscription. |
| `--shortcuts` | Suspend and resume the same WebKit document, count events, check Discover in the Game menu and Keyboard & Mouse, repeats, text fields, sheets, remapping, collisions, persistence, clearing, reset and loss of focus. Add `--fullscreen` in a foreground run to exercise native Spaces. |
| `--power` | Individual sleep and wake after a player swap, controller confirmation in full screen, held and rapid presses, Cancel, four simulated shutdown requests, late disconnect fallback, minimum display time, game close events and orderly quit. Add `--window-close` to finish through the window close button. |
| `--players` | Four simulated controllers, unused-pad hint and timeout, Home shortcut, X promotion, deliberate swaps, empty seats, reconnect, held buttons, resume and dynamic player limits |
| `--rumble` | Two identical simulated Pro Controllers, a HORIPAD and a macOS haptic profile. WebKit capability queries, effect requests, native validation, independent output, cancellation, replacement, player limits, focus loss, Home, Change Order, disconnect and close |
| `--updates` | Exercise the Home badge, hide a version, mute an item, reload preferences, verify desktop-only installation, cancel a real review sheet, and keep private copies usable. The GitHub responses are fixtures. |
| `--battery` | Simulated Mac power at launch and wake, desktop, charging, idle AC, unknown readings, low thresholds, skipped readings, bounce and queue cancellation. Also check controller charge bands, dismissal, seat changes and the unused-player shortcut. |
| `--sizes` | Small, tall, wide and 4K layouts with a three-digit battery level. Check Settings, Keyboard & Mouse, help and release notes at both extremes. Verify that Home lighting stops with Reduce Motion and behind panels. |
| `--solo` | Start a solo Comet Run with one gamepad, score the opening ring, use boosts, finish, compare the result with the saved high score and return to the title |
| `--flight` | Verify locally decoded music and effects, join the Starting Grid, leave and reconnect, launch four pilots at night, count down to the finish, hold boost through the input lock and start a rematch with the same crew |
| `--campaign` | Create a named file by controller, suspend, reload and continue a flight. Complete First Light, upgrade the ship, apply paint, replay with a ghost and toggle it off. Try independent pilots, Endless, Daily Run, all worlds, swapping courses, renaming and canceling an erase |
| `--race` | Launch games, read logs and local video, pause timers and animation frames, resume, check play history, switch games, join four pilots, disconnect, reconnect, finish a race and save a local score |

The `--race` check creates a one-player sample and a developer log in a disposable library. It exercises local video seeking with a tiny color-bar clip, a source log with a bundled script, search, controller settings and opening a reader over a suspended game. Use `--log-only` for just the reader or `--sample-only` for Comet Run. Use `PORTABLE=1 make previews` before exporting documentation images to keep personal libraries out of published examples.

The console test suite needs no private games or credentials. For an independent cartridge, follow its own test instructions in its project folder.

### Desktop input and Mac power

Use `PORTABLE=1` to leave personal projects out of the test library. The following commands build a separate Checks app. Quit the interactive preview before starting another check.

```sh
PORTABLE=1 scripts/smoke.sh --shortcuts --fullscreen --quick
PORTABLE=1 scripts/smoke.sh --offscreen --battery
PORTABLE=1 scripts/smoke.sh --preview --battery --quick
```

The first command sends synthetic key events through AppKit while a real game view is mounted. Keep the app in front while it switches Spaces. The run hides and reactivates the test window. A hidden full-screen app may return to the desktop while its window stays on a separate Space. Offscreen checks instead call the window router and simulate display transitions.

The second command exports images in `.build/previews/`. Compare `mac-amber.png`, `mac-red.png` and `mac-home-warning.png`. The third opens an interactive demo with 16%, 15%, 14%, 9% and charging in sequence. Watch for the four-second warning at 14% and immediate dismissal on external power. No system power settings are changed. Omit `--battery` in the interactive preview to see the Mac's actual status. The demo uses temporary preferences and game saves.

For a manual check, launch Comet Run and use **⌘H** twice. Check that the window stays visible and the same game resumes. Hold the shortcut to check repeat suppression. Verify **⇧⌘H** hides TeleOS, and switching to another app also suspends play. Repeat in full screen. Try changing Home to **⌘K** in **Settings → Keyboard & Mouse**, then choose an unused combination. Check the Game menu and the button at the top of a game. Clear the shortcut, test **⌘ Return** and Home, and restore defaults. Check the log search field, app menus, mouse hover, right-click details and Escape in a game.

On a suspended cover, press **X**. Verify that **Close Game** follows **Resume Game**. Select Close Game and check for the unsaved-progress warning and initial **Cancel** selection. Cancel and resume the same game. Repeat with a disposable session and confirm to close.

For hardware verification, compare Home with macOS on a desktop and a laptop. Connect and disconnect the charger, including while charging is paused. Sleep and wake the Mac, then check that the status updates without an extra low warning. The automated tests inject readings and wake notifications. They cannot verify a particular battery, charger or sleep cycle.

The Swift tests cover manifest parsing, update markers and historical play dates, media types and byte ranges, local asset boundaries, current log imports, cover decoding, recents, real controller input samples, factory and user stick calibration, light and sleep commands, charging and battery thresholds, every advertised rumble strength on both bands and grips, seat assignments, button release, time zones, midnight, daylight saving time and repeated pause events.

### GitHub and installation

Run `swift test --filter 'PackageVersionTests|PackagePolicyTests|PublishedReleaseTests|ReleaseInstallTests'`. Watch the four `Fixture` lines. At version 1.4.0 the README, developer log and unfinished art each trigger only the commit rule. The 1.4.1 bump triggers both. The suite also exercises prerelease ordering, legacy unversioned copies, XML receipts, conflicting IDs, releases behind branch tips, annotated tags, moved tags during transfer, private repositories, rate limits and offline use.

Run `PORTABLE=1 scripts/smoke.sh --offscreen --updates`. Inspect `update-item.png`, `review-release.png` and `moved-release.png` in `.build/previews/`. Verify normalized hidden versions survive restarting the update manager. The review sheet must show the exact release, commit and future alert policy. A changed tag must remove the gold badge and leave installed files alone.

The installer tests use disposable repositories, synthetic GitHub responses and a tiny signed app. They exercise repository identity, branch and commit pinning, unsafe URLs and trees, local configuration, clean fast-forwards, ignored files, shared-folder backups, XML-only controller imports, separate native consent and recovery from a failed build. They never need a token. The packaged update check also cancels each new GitHub import, checks the URL checkbox and verifies the default native confirmation action cancels.

For a real upgrade rehearsal, use two trusted revisions of a test checkout and separate writable Applications and Desktop folders. Set `TELEOS_APPLICATIONS` and `TELEOS_DESKTOP` to their absolute paths when running `make install`. Save a disposable file under each personal directory. Verify branch, source, installed version, local signature, launch readiness, recovery app, shortcuts, reminder state and personal files after the upgrade. Keep the working install and real saves out of the rehearsal. Never move a test app over a user's running copy.

Test a fresh checkout in a macOS temporary directory too. Verify the very first screenshot creates MyPhotos and can be indexed and reopened when the system uses different names for the same temporary path.

### Shop catalogs

The [shop validator](../SHOP-SPEC.md) runs without a window, network connection, account or personal library. Run the following from a trusted checkout. `make check` exercises the same cases using the TeleOS Checks app. Both include the Orbit Arcade fixture for `--example`. A regular or portable app bundles only the official Game Gallery. To validate Orbit Arcade with that app, pass the example folder or XML path explicitly.

```sh
swift build
teleos="$(swift build --show-bin-path)/TeleOS"
"$teleos" --validate-shop --gallery
"$teleos" --validate-shop --example
"$teleos" --validate-shop "Shops/Orbit Arcade/TeleOS-Shop.xml"
"$teleos" --validate-shop Tests/Fixtures/Shops/RemotePin
for example in BadFormat BadRepository ConflictingIDs EscapingAsset; do
    result=0
    "$teleos" --validate-shop "Tests/Fixtures/Shops/$example" || result=$?
    test "$result" = 64 || exit 1
done
```

* The bundled Game Gallery should verify its theme, five fallback covers and four Sustain screenshots, then list three collections with five unchecked sources. Its public source check is separate. In the offscreen Discover check, confirm all five covers, descriptions and genres appear offline. Open a Sustain screenshot full size. The matching local copy must lack the official seal, and Comet Run must offer Play.
* Expect three collections, one game with two screenshots, one controller and no unchecked sources in Orbit Arcade. The synthetic pin should print one unchecked GitHub source.
* Look for the supported format, the required GitHub URL shape, the conflicting package ID and a relative path error for the four negative examples, in order.
* `PORTABLE=1 scripts/smoke.sh --offscreen --library` verifies the resource paths and launches only the trusted bundled Orbit Relay example in an isolated game session. It pauses, suspends, resumes, checks a six-turn finish and replays without adding a game to the library. Inspect `.build/previews/orbit-relay.png` for three right-pointing arrows and a beam reaching the moon.
* To check ignore rules, copy only `.gitignore` and `MyShops/.gitkeep` to an empty disposable repository. Commit those files there. Initialize a separate repository at `MyShops/Projects/Test/` inside that copy, add a test manifest there and put a marker under `MyShops/Subscriptions/`. The disposable parent’s `git status --porcelain --untracked-files=all` should be empty. Its `git ls-files --stage MyShops` should list only a regular `.gitkeep`.

### Check the storefront

* Check **Discover** and the compass on Home. Select **Add Game** on Home and in All Games. With a controller, expect Discover immediately, including in full screen. With a mouse or keyboard, expect **Discover** and **Add Manually…**. Confirm that a controller cannot activate a manual choice left selected by the keyboard. In a normal window, cancel the manual import and verify no game was added.
* Try an empty list, just the Gallery, a shop without music and several shops. Press Up from each card or Right beyond the last. Up or Right should step through **Get notified about updates**, **Mark as unread** or **Mark as read**, the speaker when available, **Wishlist** and **Manage Shops**. Left or Down should return to the same card. An empty list offers only Wishlist and Manage Shops. Press **X** or **I** to open Wishlist directly.
* With two shops, turn alerts off for one and restart. Only the other shop’s new arrivals should light up Discover on Home. Verify that the stars shimmer gently and stay still with Reduce motion on. Check the quiet shop’s **New arrivals** shelf. After leaving, choose **Mark as unread**, back out of Discover and restart. The reminder should remain until a visit or **Mark as read**, with no extra new listings. Compare `shops-home-arrivals.png`, `shops-notifications-off.png` and `shops-unread.png`.
* Use **⌘B** while playing, change shop, open a listing and return to the same running document. Check a tall or bright background, a long title, contrast, motion reduction, muted Home, a muted shop and a catalog with no music. Return to Home and to the game. Check for silence after quitting. The audio test uses a simulated player for the fades and a real decoder without speaker output.
* Save a wish, quit and reopen offline. Verify duplicate listings share a wish, removal shows **Unavailable** and restoring the source brings it back. Change the shelf order or cover without an arrival. Add a source and confirm only the new item is marked. Check that an evicted catalog recovers at the exact accepted commit.
* In an isolated library, confirm only the verified Gallery starts trusted. Check **Settings → Manage Shops → Untrust** offline and after a restart. Add a shop with the trust box clear, cancel the warning, then opt in. Check a full-screen controller install and update, including **Cancel**, **Right → A**, revocation during confirmation and a shop that requires developer access. Confirm removal clears trust and re-adding starts unchecked. For separate per-version approvals, test a keyboard review, mismatched source, removed pin, changed permissions, changing display mode, disconnect, a held A, a second controller, Cancel, withdrawal during transfer and final approval. Confirm the suspended game and pending capture restrictions. A stale local catalog may still be read but must never authorize a withdrawn download.
* Compare `shops-home-focus.png`, `shops-controller-add-game.png`, `shops-controller-selector.png`, `shops-header-focus.png` and `shops-add-game.png`. Check the compass, the controller’s Discover hint, the single Gallery card, the highlighted Wishlist button and the two desktop choices.
* Inspect `shops-example.png`, `shops-upgrade-installed.png`, `shops-wishes.png`, `small-release-notes.png` and `tv-release-notes.png`. Check the image edges, version columns, last line, buttons, keyboard labels and enlarged preview. The app’s screenshot command is disabled while browsing or reviewing software. The test host captures its own disposable surfaces directly.

### Opt-in live Gallery check

After `make check`, use the isolated debug app below for an integration run. This contacts the public Gallery and upstream sources, accepts only the exact reviewed launch set in disposable storage and runs those games in WebKit. Inspect the pins first. Keep this separate from the offline suite. Append `--shop-browse-only` to stop after the cache checks. Append `--shop-login` only to use an existing GitHub CLI login for a higher API quota. The check stores no GitHub credentials or account preference in your normal installation.

```sh
"build/TeleOS Checks.app/Contents/MacOS/TeleOS" --smoke --offscreen --shop-live
```

Use **`--shop-edges`** for every detail and enlarged preview, and **`--shop-controller`** to include a desktop permission sheet, exact package approval, declined confirmation and confirmed installation from a simulated gamepad. Use disposable data only. The latter run requires installation, so omit `--shop-browse-only`.

Confirm startup cover loading and every listing’s captioned stills reopen offline. Check removal and re-addition by URL, a canceled install, a personal Comet Run in a library without the built-in copy and every game launch. Open Discover during play and resume the same document. Review the captures in `.build/previews/` privately.

For a separate end-to-end controller update, run the same command with **`--shop-trusted`**. The isolated check adds a temporary local catalog, opts in through the warning and uses two public Sustain releases. Verify [1.1.0](https://github.com/someone-in-texas/Sustain/commit/312dd15a4fd51a7d6d4c6cc32f1c6bb87c473b6b) and [1.2.0](https://github.com/someone-in-texas/Sustain/commit/21887be535975b3a4e6d279e5b4e35eb50fa86b8) first. The earlier version is a test fixture. The live Gallery must still list the exact second version. Confirm a controller can install the first game and update to the second in full screen. Each transfer checks its receipt and returns to **Play** without opening a desktop sheet.

### Controller profiles and screenshots

Use the [controller authoring guide](../CONTROLLER-SPEC.md) to list device identities and validate sample reports without installing a profile. Unit tests cover invalid XML, overlapping fields, signed and unsigned axes, button remaps, unauthorized drivers, bad lengths, collisions and symlinks. The screenshot tests check duplicate presses, embedded PNG metadata and dimensions, time zones, original bytes, all eight filters, chained copies, missing files and damaged images.

For a hardware check, start on Home with a game selected. Hold Capture on each of the two bundled controller types for a few seconds. Each press should save one image. Take a shot during gameplay, then suspend and capture Settings. Gallery should label the first shots **TeleOS · Home**, the gameplay shot with its game title and version, and the last one **TeleOS · Settings**. Repeat in full screen. Try another player's Capture button while a game limits input to Player 1. No gameplay input or player-switch warning should appear.

For a visual check, use `scripts/smoke.sh --offscreen --gallery`. Inspect `shot-home.png`, `shot-game.png`, `shot-flight.png`, `shot-suspended.png`, `shot-settings.png` and `shot-reader.png`. Verify a readable game frame, the TeleOS toolbar above the reader and the absence of previous capture receipts and battery warnings. Compare `photo-filters.png` with `gallery-by-game.png`.

The checks use a disposable library. To inspect the starter, run `PORTABLE=1 scripts/smoke.sh --offscreen --capture-game teleos.comet-run`. To include a trusted, built local test cartridge, pass its manifest in a temporary argument before `--capture-game`. Replace the example folder and ID with your own.

```sh
PORTABLE=1 scripts/smoke.sh --offscreen -cartridges "(\"$PWD/TestGame/cartridge.xml\")" --capture-game example.test-game
```

List additional manifest paths separated by commas inside the parentheses, and their IDs separated by spaces after `--capture-game`. The check takes a screenshot shortly after each game loads, before any controller input. Find the PNGs under `.build/previews/shot-<id>.png`. These images stay out of MyPhotos. A deliberately blank or solid-color opening frame can fail the pixel check.

### Comet Run setup

Check the signed starter offline with `build/TeleOS.app/Contents/MacOS/TeleOS --validate-starter`. The library smoke check removes the installed game from a disposable library and verifies that refresh and setup leave it removed. `swift test --filter StarterTests` covers compatible releases with synthetic GitHub responses, malformed archives, migration, save identity and preservation of personal projects.

### Campaign and saves

In a separate [game checkout](https://github.com/someone-in-texas/Comet-Run-for-TeleOS), run `node --test Tests/CometRun/*.test.cjs` for a fast check of the course rules. An automated pilot uses steering and boost to earn all 42 stars with a stock ship. Other tests cover the version 2 save migration, night formations, steering, the position of the contact plane at every camera angle, six save keys, identical checkpoint playback, upgrades, daily courses, survival, ghost scores and multiplayer rules.

Use `scripts/smoke.sh --offscreen --campaign` to exercise the packaged game and capture each world. This scenario uses a nonpersistent store and a simulated clock. Its first pilot earns the credits spent in the Hangar. A prepared sixth file opens late courses for screenshots.

#### Universal Saves · isolated development checks

Run these only in an authorized disposable development copy with Node installed. Use a temporary library and synthetic data. Do not test against an installation.

```sh
node --test Tests/Saves/conformance.cjs
swift test --filter StarterTests
make test
scripts/smoke.sh --offscreen --settings
scripts/smoke.sh --offscreen --saves
scripts/smoke.sh --offscreen --campaign
make check
```

The first command checks frozen file bytes, both save models, validators, legacy adoption, failure handling, 200 simulated handoffs, conflict resolution, history and collection integrity. The Swift tests exercise the catalog and native file boundary. The offscreen saves check uses the bundled game, Settings, Game Details, simulated input and real temporary files. It groups 13 synthetic game screenshots and a separate console capture, pages through thumbnails and checks controller restrictions, cancellation, scoped export, deletion and restore.

Keep the campaign checks across launches in `make check`. One readable pilot should import with a single **1 save imported** notice, no prompt and no focus change. Reopening should keep the pilot and show no notice. Test the same steps in full screen. In a normal window, check that a damaged file requires review, **Cancel** has focus and the original progress survives cancellation.

Repeat the [player procedure](SAVE-DATA.md) with a real controller and removable storage. Check six occupied files, Ivy from File 02 to 05 and back, divergent branches, an unavailable game, a second launch, a shared scorebook and a gallery duplicate. Verify no controller can confirm export, import, deletion or replacement. Test Cancel, protected damaged files, a full volume and a disconnected device. Record exact OS, architecture and native or translated execution. Check VoiceOver on-screen separately. Offscreen input cannot certify a physical controller, VoiceOver or a different CPU.

#### Phase 7 release checklist for Comet Run

1. In the [game repository](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/docs/TESTING.md), run `node --test Tests/CometRun/*.test.cjs`. The drawing checks exercise checkpoint continuity, shared road and wing lighting, steep banks, Reduce Motion, the perfect-pass glint, nozzle positions and the last visible frames of missed rows. Inspect screenshots separately for visual quality.
2. With `PORTABLE=1`, run `scripts/smoke.sh --offscreen --campaign`, then `--solo` and `--flight` separately. Inspect the title, seven worlds, Hangar, grid, paused flight and unlocked podiums in `.build/previews`. Repeat on an offline browser from the game’s `site/index.html`.
3. Use a disposable older pilot with a checkpoint and ghost. Fly First Light through the first hoop, resume Moonwake at a gate and suspend and resume during a sector change. Check the gate opening, attached exhaust, ghosts, finish order and score with the same starting state and inputs.
4. Compare an 850 × 480 window, 1080p and a 4K backing buffer where available. Include Reduce Motion, missing sheets, sharp turns, Whiteout’s steep rise and four simultaneous night boosts. Look for clipped focus, unfinished skies or corners, flickering rails and false pickup reflections. Check frame intervals and the actual canvas dimensions on the same Mac at real speed. A stepped test clock cannot establish display performance.
5. Compare the title with the cover. Both cyan trails should disappear behind the rim nearest the ship and emerge over the opposite rim. Check the lower racing nose and attached exhaust through both banks, on the Starting Grid and on the podium.
6. Miss a hoop, a crystal, a moving rock and a power cell. Swerve across each path just after passing. Look for the ship through each object, with no late hit or pickup. Watch the entire object leave the frame. On Moonwake, turn immediately after the first clean gate. The rails should slide in front of the ship and below the score, with no damage. Pause and resize near the bottom edge, then resume. A late join must not bring back a broken fence.

At the end of `make check` and `make previews`, the Checks app creates a fresh, uniquely identified on-disk WebKit store. It fills all six files through the game menus in an 850 × 480 view, starts and saves a flight in each and quits. A second process verifies every name and checkpoint, checks that the controls fit the TV layout and resumes the sixth pilot on a 3840 × 2160 flight canvas. The script removes its temporary store on exit.

### Update dots after testing

The developer scenario captures `update-dot.png` and checks that reading a log preserves the dot, launching the updated game clears it and resuming an old build leaves a newer release unread. Prefer these isolated checks. If you playtest in the installed app, use **Game Details → Mark as Unread** afterward or run the [agent command](../CARTRIDGE-SPEC.md#after-a-playtest) with the game's ID. The dot should still be present after relaunching TeleOS.

### Source change regressions

Run `scripts/test.sh --filter ShopSourceMovesTests`. The [contract vectors](../Tests/Fixtures/source-moves.json) and the two unmodified public package manifests exercise the original 1.2.0 subscription, the incompatible 1.2.7 refresh, the new Gallery and a second game. Test both sides of the receipt write and reject edits, other shops, direct copies and unverified files. For offscreen checks append `--hidden` to `scripts/smoke.sh --offscreen --source-moves`. The debug host keeps the window and its sheets off the desktop and ignores pointer input.

On a disposable library also verify physical pad handoff, disconnect, focus loss and B cancellation in full screen. In a normal window, test a different owner and a revoked shop. Verify all three GitHub destinations before clicking. Recheck after changing the proposal, then repeat offline. Confirm the old game plays and no update channel changes until a successful second review.

## Hardware and visual checks

The native tests below supplement the simulated player and display checks.

1. **Controller** — In Controllers, open a player and select Test Buttons & Sticks. Move both sticks and test the D-pad, triggers, shoulders and face buttons. Hold B to finish. Verify that Home opens the console without sending a game button. Use Menu + View as a fallback.
2. **Numbering** — Connect two original Nintendo Switch Pro Controllers and a wireless HORIPAD over Bluetooth. Check that three seats are occupied. Swap the two Nintendo pads. Each pad should show as many steady lights as its current player number. Wait through macOS setup and at least one ten-second refresh. Check again after switching away from TeleOS and back. With Restore lights on connect enabled, a late change to one light on Player 2 should correct itself.
3. **Sleep** — Select Disconnect Controller for one player. The other pads should stay connected. Press a button on the sleeping pad. Confirm that its pairing survives and the player number and lights return when the seat is still free and Restore lights on connect is on.
4. **Handoff** — In a single-player game, move Player 2’s right stick. The four-second hint should appear without moving the camera. Press Home on that pad, then X in Change Order. Return Home and resume. Check that the former Player 1 now gets the hint and the new one controls the game.
5. **Window modes** — Leave the keyboard selection on Windowed and press A on a controller. The game should remain in full screen. Verify Add Game can open Discover while Add Manually, Show in Finder, Bluetooth Settings and file import remain unavailable. Return to a normal window with ⌃⌘F and verify the desktop actions return. Saving within the game should work throughout.
6. **TV** — Mirror the Mac to an AirPlay display. Check corners, controls, titles, game text and sound from the couch, then compare TV scaling on and off. Check latency and audio routing on the actual receiver. A 4K backing-surface capture alone cannot measure this.
7. **Saves** — With a disposable cartridge or an unused slot, save, quit, reopen and verify progress. Use a separate browser profile to test export and import. Keep personal saves out of the repository and test fixtures.

For an idle check, leave two original Pro Controllers untouched for at least 16 minutes while TeleOS is active. On the test Mac the GameController HID driver logged `disconnectIfIdle` for each after about 929 seconds, even with charging and regular status reads. A Bluetooth connection request alone could not wake either pad. Press a button on each to reconnect and check the seats and lights again.

Use `scripts/smoke.sh --offscreen --power` for the controller route and add `--window-close` for the window close route. Both use simulated controllers. Run `scripts/smoke.sh --offscreen --stats` for controller navigation between a date, periods and a long ranking. On a real desktop, check full screen and windowed Home. Press Up and hold A through the Power warning. Try rapid taps, release and check Cancel is still selected. Confirm only when you intend to shut down. With no game open, P, ⌘Q and the window close button should show shutdown directly. With a game open, verify that canceling the unsaved progress warning preserves the session.

For the log buttons, run `scripts/smoke.sh --offscreen --developer`. Compare `home.png`, `add-game.png` and `no-log.png`. All six Home buttons should stay in place. Gallery should be available on all three screens regardless of the selected cover. The Game menu still disables Developer Log when there is no log. In `settings-build.png` and `teleos-log.png`, check the build label and short release notes. The test verifies the packaged version and restores the selection while a game remains suspended.

On Home, watch both ring arcs and the cloud tops for a minute. They should change light slowly while the painting stays fixed. Turn on Reduce Motion to stop the lighting and stars. Check the thin gold border on unplayed games in `home.png` and `update-dot.png`. It should pulse gently even when a cover has the outer cyan selection ring. In `new-games-steady.png`, Reduce Motion is on. Only unplayed games should have gold borders, to the left of the selected suspended game. The developer check also verifies failed launches, log reading, first play, restored history and the blue dot after an update.

When preparing a release, update the version and build in [Info.plist](../Resources/Info.plist). In the [TeleOS log panel](../Sources/TeleOS/Home/PanelScreen.swift), label the previous entry with its old version and build, then write one short note for the new release. The current entry and Settings share the installed app’s version label.

With **Menu sounds** off, compare moving between covers, stepping through a list, opening a panel and backing out. On a Switch Pro Controller, check that the four cues feel light and distinct, especially when scrolling quickly. Holding a direction at the end of a row should stop the ticks. Only the navigating pad should respond. Switch off **Settings → Menu haptics** and restart. Check that navigation stays quiet and games can still vibrate. The offscreen rumble test checks simulated motors and the encoded Pro Controller signals.

For a hardware rumble check, look for the waveform and **Rumble** label on each supported pad in Controllers and in the player details. Use the [cartridge example](../CARTRIDGE-SPEC.md#rumble) in a game with both players enabled. Trigger a short pulse on each player separately, then interrupt a longer pulse with Home. Verify that vibration stops and stays off on resume. Swap the controllers and repeat. The regular test targets never vibrate or put hardware to sleep.

Check battery changes in **Controllers** without pressing a button. Nintendo full reports carry the current charge band. TeleOS polls pads that send only simple reports and macOS battery profiles every ten seconds. Plug in a low controller and look for the green Charging label. Run `scripts/smoke.sh --offscreen --battery` to check the warning and its dismissal without draining a real battery.

The [Switch adapter](../Sources/CartridgeKit/SwitchPad.swift) matches the Bluetooth transport, name, vendor, product and complete HID descriptor before writing. The [report layout](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/bluetooth_hid_notes.md), [subcommands](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/bluetooth_hid_subcommands_notes.md), [calibration blocks](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/spi_flash_notes.md) and [rumble encoding](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/rumble_data_table.md) describe the wire format.

Run `build/TeleOS.app/Contents/MacOS/TeleOS --check-controller` to listen for verified pads and input. With the console closed, append `--light` to assign lights in diagnostic discovery order. The separate `--test-sleep` option requires exactly one supported Bluetooth pad and waits for it to wake after a button press.

## Example captures

| All Games focused on Home | Only the game played on the selected day |
| --- | --- |
| ![All Games with the same ring as a highlighted cover](images/all-games-focus.jpg) | ![A day with one game played](images/stats-one-game.jpg) |

| Battery levels and rumble support with four simulated controllers | Player settings while charging |
| --- | --- |
| ![Rumble is available on both Switch Pro Controllers](images/controller-batteries.jpg) | ![Player 2 charging at one bar with no critical warning](images/charging-player.jpg) |

| Change Order with simulated controllers | Comet Run developer log |
| --- | --- |
| ![Change Order](images/controller-order.jpg) | ![Developer Log](images/developer-log.jpg) |

| Home with a temporary game that has no log | Settings → TeleOS Developer Log |
| --- | --- |
| ![Gallery between Controllers and Play Stats](images/no-log.jpg) | ![TeleOS release notes over the suspended test game](images/teleos-log.jpg) |

| Game actions in All Games | Per-game play history |
| --- | --- |
| ![Play, Go To, Developer Log and Play Stats](images/library-actions.jpg) | ![Total time, days played, first and last dates and the busiest day in Comet Run](images/game-stats.jpg) |

[Home and Play Stats](../README.md) · [Cartridge specification](../CARTRIDGE-SPEC.md) · [Controller profiles](../CONTROLLER-SPEC.md)
