# TeleOS cartridge format 1

A cartridge is a folder containing a UTF-8 file named **cartridge.xml** and a browser-ready game. It can live alongside an existing web project. TeleOS reads the project in place and has no build step inside it.

[Comet Run](https://github.com/someone-in-texas/Comet-Run-for-TeleOS) is a complete offline example. [The Lantern Isles manifest](Examples/LanternIsles/cartridge.xml) shows a large embedded cover, a compiled game, and a separate developer log.

## Smallest game

Put this manifest next to an `index.html`, then choose the folder with **Add Game** in TeleOS.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<cartridge schema="1" id="studio.cloudwalk">
  <title>Cloudwalk</title>
  <runtime type="web"/>
</cartridge>
```

A larger project might use this layout.

```text
Cloudwalk/
  cartridge.xml
  cover.jpg
  dist/
    index.html
    updates.html
    assets/
      game.js
      level.glb
```

```xml
<cartridge schema="1" id="studio.cloudwalk">
  <title>Cloudwalk</title>
  <developer>Cloud Studio</developer>
  <version>1.0.0</version>
  <updatePolicy>version</updatePolicy>
  <updated>2026-12-16</updated>
  <genre>Adventure</genre>
  <players min="1" max="4"/>
  <description>Explore the floating gardens with friends.</description>
  <controls>Use the left stick to move and A to jump.</controls>
  <runtime type="web" root="dist" entry="index.html"
           viewportWidth="1440" network="offline" suspension="managed"/>
  <input gamepads="standard"/>
  <developerLog src="updates.html"/>
  <icon src="cover.jpg"/>
</cartridge>
```

The manifest, title, identifier and runtime are required. Optional elements may appear once. Use plain text and escape XML characters such as `&amp;`. The manifest limit is 8 MiB including the icon. DTDs and entity declarations are rejected.

## Identity, metadata and paths

| Name | Meaning |
| --- | --- |
| `schema` | Exactly `1` on the root element. |
| `id` | A stable ID up to 120 characters, such as `studio.cloudwalk`. Use dot-separated labels of at most 63 characters, starting with a lowercase ASCII letter. Digits and interior hyphens are allowed. |
| `title` | The Home label, up to 80 characters. |
| `developer`, `genre`, `version` | Display text up to 100, 40 and 32 characters respectively. |
| `updatePolicy` | Optional plain-text child. One of `commit`, `version` or `release` in lowercase. |
| `repository` | Optional HTTPS GitHub URL, such as `<repository>https://github.com/OWNER/REPO</repository>`. A shared folder or ZIP can use it to look for updates. A Git checkout follows its own origin instead. |
| `updated` | Calendar date as `YYYY-MM-DD`. |
| `players` | Inclusive `min` and `max` in 1–4. Each omitted attribute defaults to 1. TeleOS routes the first `max` player numbers to the game. Your game controls joining and leaving within that limit. |
| `description`, `controls` | Up to 480 and 360 characters for Details. Favor a couple of short sentences for a TV. |
| `icon` | A relative `src` beside the manifest or base64-encoded bytes inside the element. PNG, JPEG or WebP up to 5 MiB decoded and 4096 pixels per side. Use a square cover around 1024–1536 pixels. |
| `minimumTeleOSVersion` | Optional plain child such as `<minimumTeleOSVersion>2.0.0</minimumTeleOSVersion>`. A [minimum console version](SHOP-SPEC.md#require-a-teleos-version) keeps the listing visible and locks incompatible installs and updates. |
| `shopListing` | Optional shop icon, captioned screenshots, recommended age, requirements and other details. |
| `runtime` | `type="web"`. The optional `root` defaults to the manifest directory. The optional `entry` defaults to `index.html` inside that root. Both the game entry and log must be existing .html or .htm files. |
| `input` | A gamepad profile and optional selectors for the native controller action and windowed-only controls. |
| `developerLog` | A distinct, local HTML file relative to the runtime root. See below. |
| `portableSaves` | Recommended for persistent progress. Declare `api="1"`, `model`, `slots`, `schema` and a local `validator` under the runtime root. See [Universal Saves](#saves-and-activity). |

Since TeleOS 3.0.2, games with `portableSaves` can include [`teleos-save-migration.json`](docs/save-migration.md) in the runtime root to declare older save keys and their limits.

Paths use plain relative names, forward slashes and no URL escaping. Use `root="."` for the cartridge directory. Paths with absolute references, empty components, traversal or escaping symbolic links are rejected. The runtime can request files under its root. **Ship a dedicated public directory** and keep secrets, private notes and source control files outside it. Only add trusted cartridges.

The app refuses duplicate IDs in one library. The ID owns the save store, play history and recency. Keep it unchanged across game updates, title changes and moves. Choosing a different ID starts with a separate store.

## Listing a game in a shop

Use distinct screenshots from actual play. Fill the source frame, let TeleOS fit it to the preview and write a short caption for each one. The [default-branch cover](SHOP-SPEC.md#refresh-cover-art-without-republishing-a-shop) can change without a shop edit. Each pinned game keeps its own screenshots and executable. A wishlist entry, age recommendation or controller approval cannot change the game’s network policy.

Keep the title, developer, description, genre, player limits and controls in their usual fields. Add a single optional [`shopListing`](SHOP-SPEC.md#describe-an-item-in-its-package) directly inside `cartridge`. The [Orbit Relay example](Shops/Orbit%20Arcade/packages/Orbit%20Relay/cartridge.xml) includes two screenshots and age guidance. A separate listing icon affects only the shop. If omitted, the regular cover is used.

Place listing images relative to `cartridge.xml`. You can keep them outside the runtime directory. Shop validation checks all of these files and the regular cover against the [shop media limits](SHOP-SPEC.md#paths-media-and-bounds), including 4 MiB per image. A preview never requires the game to start.

By default a shop follows your listing. A curator can [supply their own description, genre, cover or screenshots](SHOP-SPEC.md#choose-a-shop-description-cover-and-screenshots) for that shop. A fallback cover lets your default-branch artwork refresh independently. The cover on Home still comes from your installed cartridge.

## Choose when players hear about an update

For a new independent game, keep the existing version element and add one sibling inside `<cartridge>`.

```xml
<version>1.4.0</version>
<updatePolicy>version</updatePolicy>
```

* **`version`** alerts players only for a higher manifest version. Keep `1.4.0` while editing a README, writing a log or trying new art. Ship the playable build as `1.4.1`. A fresh install still reads the branch, including work in progress.
* **`commit`** offers each eligible commit. A version is optional. A shared folder with a repository URL starts tracking commits when its manifest first matches the branch.
* **`release`** requires a published, stable GitHub release on the tracked branch. Put the policy in the tagged manifest too. For `1.4.0` use `v1.4.0` or `1.4.0`, never move the tag, and publish a new number for corrections. Use releases or distribute a reviewed, pinned build for a predictable first install.
* **Omitted** keeps commit checks in clones and the original version or manifest check in shared copies. A package needs a GitHub source to receive alerts. Bundled cartridges update with TeleOS.

For `version` and `release`, use one to three unsigned decimal components with no leading zeroes. `1`, `1.0` and `1.0.0` tie. `1.9` precedes `1.10`. SemVer prereleases sort below their stable version, and `+build` never raises precedence. Unsupported policies and invalid required versions produce errors. Legacy labels remain valid without a policy.

To migrate an existing game, include the new declaration in an update eligible under the **old** policy. Increment the version for shared copies. If moving away from `release`, publish the change in a newer tagged release. Players review the proposed setting and accept it when installing. Keep the same ID and repository. A clone follows its actual origin and branch. See [update rules and examples](docs/UPDATES.md#package-update-policies).

## Update badges

Publish a new `version` with each playable release and set `updated` to the local release date. Bump the version even for a second release on the same day. TeleOS compares these two values and the SHA-256 of the entry HTML (up to 2 MiB) with the last revision played. A change to any of them lights the blue dot. This catches new bundle names in generated HTML. If only an external script, stylesheet or other asset changed, update the manifest. Copying identical files or editing a separate log alone leaves the dot unchanged.

TeleOS checks on library load, on activation and on return to Home. Use **All Games → Refresh Library** for an immediate rescan. A game with no play history starts with a gold border at the left of Home and no blue dot. The first foreground play for that ID removes the gold border. Updating the game or marking it unread preserves that history. When upgrading from a TeleOS build without revision tracking, a release date later than the last local play date counts as an update. Otherwise the current revision becomes the starting point.

Opening the updated game in the foreground or resuming that build clears its dot. Reading the log, hovering, opening Details and resuming an older suspended build preserve the update. Close the old session and launch the new build when ready.

### After a playtest

Prefer the isolated checks in [Testing](docs/TESTING.md). If you play a release in the user's normal installation, leave the update visible for the next player. After testing, choose **Mark as Unread** in Game Details or the cover's context menu, or run this command with the manifest ID.

```sh
"$HOME/Applications/TeleOS.app/Contents/MacOS/TeleOS" --mark-unread teleos.comet-run
```

The installed executable validates the ID, sets a persistent flag and notifies an open console. It exits without launching the game or changing its saves, activity or recency. An unknown ID prints the available IDs and exits with status 64.

## Embedded cover

Replace the entire `<icon src="cover.jpg"/>` with the output of these commands. Use raw base64 text without a data URL prefix. Whitespace is allowed.

```sh
printf '<icon encoding="base64">\n'
base64 -i cover.jpg -b 76
printf '\n</icon>\n'
```

The decoder uses the actual file type. If the icon is omitted, Home draws a title tile.

## Developer logs

```xml
<developerLog src="updates.html"/>
```

Select the game in **All Games → Developer Log**, open its **Game Details → Developer Log** or press **L** on the Home cover. The reader displays the current file, styles, scripts, images and local videos in its own temporary WebKit store. Opening a log does not mark a game played or close a suspended session. The reload button and **⌘R** read the latest files from disk. Refresh the library if the manifest itself changes.

Use ordinary anchors, buttons, headings, dialogs and media controls. Local links work within the reader. Links to the game's entry or `/` start or resume the game in TeleOS. A fragment can be passed on a fresh launch. Other local links that request a new window stay in the reader. External navigation is blocked. The reader has no console script bridge or access to game saves. It follows the game’s resource policy.

### Optional live HTML when using a bundler

A source log may change more often than its compiled scripts. For a project that builds scripts into hashed bundles, use a source map like this one.

```xml
<runtime type="web" root="dist" entry="index.html" viewportWidth="1440"/>
<developerLog src="game-progress.html">
  <source html="game-progress.html" assets="public">
    <import path="src/journal.ts" bundle="assets/journal-*.js"/>
    <import path="src/journal.css" bundle="assets/journal-*.css"/>
  </source>
</developerLog>
```

* The ordinary `src` is the working, compiled log in `dist/`.
* The optional `source` names an HTML file relative to the **manifest**. TeleOS reads its bytes directly. The optional `assets` directory is also relative to the manifest. It supplies current public media in the reader. Only that HTML file and the explicitly mounted public assets become available alongside the compiled site.
* Each `import` maps a requested site path without its leading slash to an existing JavaScript module or stylesheet under the **runtime root**. A single `*` in the final filename can match a build hash. It must match exactly one file. A small module import or CSS import keeps relative dependencies anchored to the compiled bundle.
* The reader resolves these paths on open and reload. It falls back to the compiled log if the development files or unambiguous bundles are unavailable. Rebuild the game normally when changing its TypeScript, bundled styles or generated feeds. HTML and ordinary public media changes need only a reload.

The source and build remain read-only. TeleOS never starts a development server or executes a build command from a cartridge.

## Running in TeleOS and in a browser

The app hosts each game in a native window with an embedded WKWebView. A [WebKit URL scheme handler](https://developer.apple.com/documentation/webkit/wkurlschemehandler) reads the files from disk. For the example above, the URL is `teleos://studio.cloudwalk/index.html`. Requests for `/` resolve to the game entry. Ordinary relative and root-relative URLs both work. Use static files with extensions and browser-compatible JavaScript. ES modules, CSS, fonts, textures, WebGL, local JSON, WebAssembly, GLB models, captions and audio/video can all be served by the local file handler.

* `GET` and `HEAD` work within the current cartridge. Single byte ranges support seeking. URL queries are ignored for file selection. Files are served with `Cache-Control: no-store`.
* The default `network="offline"` content policy allows local, blob and data resources. `network="https"` additionally permits HTTPS and secure WebSocket resources subject to WebKit security rules and CORS. Navigation stays in the cartridge. Embedded frames, plug-ins and form submissions are disabled. Use in-page UI instead of popups.
* TeleOS does not transpile source, run a backend, install a service worker or emulate a server API. Bundle what your game needs. Avoid requiring HTTP-specific origins, third-party login windows or a hard-coded localhost URL.
* Omit `viewportWidth` for games that handle screen scaling themselves. A value of 640–3840 sets a reference width in CSS pixels. With TV scaling enabled, zoom is clamped to 1–4× using the lesser of the view width and the width fitting its height at 16:9. Keep a responsive layout for smaller windows, size canvas backing stores for display density and cap pixel counts to suit your renderer.
* No TeleOS script tag is needed in the game. Keep standard keyboard, pointer and Gamepad API behavior. Feature-detect the optional bridge for extra console features.

## Controllers

Read `navigator.getGamepads()` once per animation frame. In TeleOS it returns a fresh four-slot array of immutable snapshots or `null` for vacant seats. Players 1–4 have indexes 0–3. Do not cache snapshots or assume that slots are contiguous. Connected and disconnected events include an `event.gamepad`. Read the initial array too, since a controller may already be connected at launch.

Starting in TeleOS 1.4, games can opt into short-tap buffering with `window.TeleOS?.pollGamepads?.() ?? navigator.getGamepads?.() ?? []`. Call it once at the start of each animation frame and share the result with all input consumers. If a standard button went down and back up between polls, the first poll within 80 ms still sees a press. The next poll returns its live state. Multiple taps of one button between polls count once. Sticks stay live. Suspension, disconnection and removing a seat clear its pending taps. The standard browser API still reports the instantaneous state.

### Player limits and controller order

The default input limit is the manifest’s `players.max`. Omitting `players` gives the game Player 1 alone. A game with `max="2"` receives seats 1 and 2. Higher slots are `null`, including at launch and resume. An empty seat stays empty until filled. The host ignores extra gameplay input, shows the controller’s number and lights briefly, and keeps Home available on every pad.

Choose **Home → Controllers → Change Order** to move a controller into an open seat or swap two numbers. Press **X** there on the desired controller to promote it to Player 1. Home on a pad displaying the hint goes straight to this screen. Reordering is shared across cartridges for this console session. The running game stays suspended and receives its updated inputs on resume. Treat each index as a player number, even when controllers have identical model names.

Games with separate solo and multiplayer modes can narrow the limit. Keep slots available in a join screen or a game like Comet Run where players may join mid-round.

```js
// In a cartridge with <players min="1" max="4"/>
function enterSolo() {
  window.TeleOS?.setPlayerCount(1)
}
function openLobby() {
  window.TeleOS?.setPlayerCount(4)
}
```

An accepted count is an integer from 1 through `maxPlayers`. The function returns a boolean. A lower limit hides excluded pads immediately. Raising it supplies fresh input on the next native update. Players who were holding a control must release it first. A new document starts at the manifest limit. In a standalone browser, apply your game’s own player count to its input loop.

### Button positions

The default `gamepads="standard"` uses browser positions. On Switch-style hardware `pad.switchLayout` is true, so the physical **A** button is index 1. Other gamepads typically have A at index 0.

| Index | Standard position |
| --- | --- |
| Buttons 0, 1, 2, 3 | Bottom, right, left, top face buttons |
| Buttons 4, 5 | Left and right shoulders |
| Buttons 6, 7 | Left and right triggers |
| Buttons 8, 9 | View/− and Menu/+ |
| Buttons 10, 11 | Left and right stick clicks |
| Buttons 12–15 | D-pad up, down, left, right |
| Button 16 | Reserved for Home and always neutral |
| Axes 0–3 | Left X/Y, right X/Y. Positive points right and down. |

```js
function readPlayers() {
  for (const pad of navigator.getGamepads?.() ?? []) {
    if (!pad) continue
    const primary = pad.switchLayout ? 1 : 0
    movePilot(pad.index, pad.axes[0], pad.axes[1])
    setBoost(pad.index, pad.buttons[primary]?.pressed ?? false)
  }
}
```

Use rising edges for menu actions. Clear held keys and pointer state on blur and disconnect. Support play without a controller. Device serial numbers, light commands, sleep and pairing stay native.

TeleOS reserves Home and Capture on all controllers, including seats above the current player limit. A Capture press or ⇧⌘S saves a PNG of the game without interrupting play. Its metadata uses the foreground session's cartridge ID, title and version, even if a newer manifest is already on disk. A screenshot of Home, any TeleOS menu or the log reader is attributed to TeleOS. Cartridges have no API to capture or browse these files. See the [controller specification](CONTROLLER-SPEC.md) for custom input profiles.

The optional `horipad-native` profile is for games with their own raw HORIPAD support. Only the verified Bluetooth HORIPAD gets an empty mapping, 16 buttons and five axes. Axis 0 is the eight-way hat scaled from −1 to 1 clockwise from up, with an out-of-range neutral value. Axes 1–4 are the two sticks. Buttons 12–15 are neutral in this mode. Other controllers still use standard positions.

An optional `controllerPanel=".my-controller-mount"` CSS selector on `input` designates a container whose children TeleOS replaces at runtime with a **Manage controllers in TeleOS** button. Reserve that element for browser-specific setup. Your own controls and binding screens can stay separate. New games can call `window.TeleOS?.showControllers()` directly.

### Rumble

Use the [Gamepad API](https://www.w3.org/TR/gamepad/#gamepadhapticactuator-interface) on the player’s current pad. The original Nintendo Switch Pro Controller over Bluetooth and controllers with a macOS haptic engine expose `vibrationActuator`. On unsupported pads, including the wireless HORIPAD, it is `null`. No manifest change is required.

```js
async function impact(playerIndex) {
  const motor = navigator.getGamepads?.()[playerIndex]?.vibrationActuator
  if (!motor?.playEffect) return
  const caps = window.TeleOS?.getRumbleCapabilities?.(playerIndex)
  // Pick two distinct steps when the controller has a known strength table.
  const levels = caps?.magnitudeLevels
  const strongMagnitude = levels?.find(n => n >= 0.6) ?? 0.6
  const weakMagnitude = levels?.find(n => n >= 0.2) ?? 0.2
  try {
    await motor.playEffect('dual-rumble', {
      duration: 120, startDelay: 0, strongMagnitude, weakMagnitude
    })
  } catch {
    // A standalone browser may refuse haptics. Gameplay can continue.
  }
}
```

Call once on an event such as a landing. Both magnitudes range from 0 to 1. Use `strongMagnitude` for a low thump and `weakMagnitude` for a higher buzz. Times are in milliseconds. Each field defaults to zero.

`TeleOS.getRumbleCapabilities(index)` takes the same zero-based index as `navigator.getGamepads()`. It returns `null` for absent, unsupported or excluded players and while the game is suspended or closing. Otherwise it returns a read-only object.

| Field | Bluetooth Switch Pro Controller | macOS haptic engine |
| --- | --- | --- |
| `minMagnitude`, `maxMagnitude` | 0, 1 | 0, 1 |
| `magnitudeLevels` | Ordered array of 100 values, including off at index 0 | `null` when hardware precision is unknown |
| `strongFrequencyHz`, `weakFrequencyHz` | 160, 320 | `null`, `null` |
| `maxDuration`, `maxStartDelay` | 5000 ms each | 5000 ms each |

On a Pro Controller each band has 99 nonzero [amplitude codes](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/rumble_data_table.md#amplitude-table). Both grips receive the mix. Any positive input rounds to the closest nonzero step. Steps are unevenly spaced and adjacent commands may feel similar. For other pads, TeleOS checks [controller haptics](https://developer.apple.com/documentation/gamecontroller/gcdevicehaptics) and passes each [intensity](https://developer.apple.com/documentation/corehaptics/chhapticevent/parameterid/hapticintensity) to macOS with different sharpness values. The controller determines the physical result.

`playEffect` resolves to `"complete"` or `"preempted"`. Another effect on that pad replaces the previous one. Use `motor.reset()` to stop it immediately. The compatibility method `pad.hapticActuators[0]?.pulse(value, duration)` drives both bands and resolves to a boolean.

Only the active game’s visible seats can vibrate. Losing focus, suspending, closing, unplugging or reducing the player count cancels affected pulses, including delayed ones. Re-read the pad after a controller change. A cached actuator cannot operate the new occupant of a seat.

## Full screen

Display mode is controlled with the Mac keyboard and mouse. The console skips the display toggle during gamepad navigation. While entering, using or leaving full screen, the host blocks native file pickers and downloads. It dims and disables file inputs, download links and elements marked with `data-teleos-windowed`. Add that attribute to a custom button that triggers a file operation.

```html
<button data-teleos-windowed>Import save</button>
```

Existing games can list matching controls as a CSS selector on the manifest’s `input` element. The console also checks controls inserted after page load.

```xml
<input gamepads="standard" windowedOnly="#export, [data-action^='import:']"/>
```

For canvas interfaces, check `window.TeleOS?.fullscreen` when drawing or handling a file action. Use the `teleos:fullscreenchange` event on `window` to update the interface when the mode changes. A suspended game may receive that event. CSS can match `html[data-teleos-fullscreen]`. Leave `data-teleos-disabled` to the bridge. Ordinary in-game saving to web storage works in both modes.

## Home and suspension

On Mac, **⌘H** suspends a game and resumes it from Home. **⌘ Return** and the physical Home key also work. Players can change the primary shortcut in **Settings → Keyboard & Mouse**. Keep ordinary keyboard controls usable without Command. Escape belongs to the running game. Text fields retain editing keys. Hiding TeleOS with **⇧⌘H** or switching applications suspends play. A Mac battery warning leaves the session running.

Only the main game document receives the bridge. The log reader has its own temporary data store. The following API is available at document start.

| Member | Meaning |
| --- | --- |
| `window.TeleOS.version` | Number 1 |
| `window.TeleOS.id` | Current cartridge ID |
| `window.TeleOS.maxPlayers` | Player limit declared by the manifest |
| `window.TeleOS.playerCount` | Current number of eligible player slots |
| `window.TeleOS.setPlayerCount(n)` | Narrow or restore the number of eligible slots |
| `window.TeleOS.getRumbleCapabilities(index)` | Read [rumble](#rumble) strengths and timing limits for a visible player, or `null` |
| `window.TeleOS.suspended` | Whether Home has suspended this document |
| `window.TeleOS.fullscreen` | Whether desktop actions are restricted for full screen |
| `window.TeleOS.home()` | Return to Home |
| `window.TeleOS.showControllers()` | Suspend and open native Controllers |

Home retains one live game in memory, neutralizes inputs and suspends WebKit media. It sends `blur` and `teleos:suspend` to the window. Resume restores the current gamepad snapshots, sends `focus` and `teleos:resume`, and keeps the same document. Closing sends `teleos:close` and a non-persisted `pagehide` so games can finish synchronous saves. These last callbacks depend on a responsive renderer. Save during play too.

* **Managed** is the default. TeleOS pauses main-window animation frames, function-based timeouts, intervals, running document animations and the game's `performance.now()` clock. Resuming preserves timer deadlines and removes suspended time from frame timestamps.
* **Cooperative** (`suspension="cooperative"`) leaves scheduling and clocks with the game. Pause your simulation yourself, including sound scheduling and any workers. Reset frame deltas on resume.
* Neither option freezes wall-clock time, outstanding promises, external work, network activity or independent workers. Handle these resources explicitly. For large or unusual engines, use the lifecycle events even in managed mode.

```js
window.addEventListener('teleos:suspend', () => {
  heldKeys.clear()
  worker?.postMessage({ type: 'pause' })
  saveProgress()
})
window.addEventListener('teleos:resume', () => {
  lastFrame = undefined
  worker?.postMessage({ type: 'resume' })
})
window.addEventListener('teleos:close', saveProgress)
```

## Saves and activity

**Use [Universal Saves spec 1](docs/SAVE-AUTHORING.md) by default for persistent progress.** Add one optional declaration next to `runtime`. The bundled [Comet Run](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/cartridge.xml) uses six independent files.

```xml
<portableSaves api="1" model="independent" slots="6" schema="1" validator="validators/pilot-v1.json"/>
```

Use `model="shared" slots="1"` for one linked book. Ship its bounded JSON validator. Feature-detect `window.TeleOS?.saves?.version === 1`. Use `list`, `read`, token-checked `write` and `erase` and register a synchronous final snapshot with `setCheckpointProvider`. Save throughout play. The game owns its schema. TeleOS owns identity, import, export, history and confirmation. API 1 and exchange 2 remain supported for unchanged games as newer versions arrive. Read the [transfer and recovery guide](docs/SAVE-DATA.md).

Every cartridge ID retains its own WebKit store. Existing games without a declaration keep their current storage. Browsers and TeleOS have distinct stores. A copied save does not synchronize later progress. On a managed error preserve the last good file and surface the failure. Never switch silently to old keys.

Play Stats records foreground time per ID and local day, independently of game saves. It includes time in game menus. Home, the log reader, inactive windows, loading and suspended games add no play time. The console checkpoints approximately every 20 seconds and on normal transitions. Quitting or switching games ends the in-memory session. Resume after a relaunch depends on the game's own save system.

## Preflight

1. Build the static files and test your existing browser entry.
2. Open the manifest with **Add Game**. Check artwork, Details, controls and the optional log.
3. Play in a small window and in full screen. Check text and edge controls from a TV viewing distance.
4. Use Home while a button is held. Resume, disconnect a pad, reconnect it, and check for stuck actions or large time jumps.
5. Save and close the game. Reopen it and confirm that progress persists and the log opens independently.
