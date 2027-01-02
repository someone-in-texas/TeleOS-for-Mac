# TeleOS shop format 1

A shop is an ordered set of links to games and controller profiles. Each package author owns their title, version, listing and software. A shop author chooses the shelves, sources and presentation. Start with [a game and one XML file](https://teleos.games/developers/shops/). Your players can add the shop by pasting its GitHub address.

Choose **Discover** on Home to browse shops. With a controller, **Add Game** also opens Discover. Keyboard and mouse users can choose Discover or **Add Manually…**. In a normal window, use **Manage Shops → Add Shop** to review a GitHub address or **Local folder** to open a developer checkout. The offline validator uses the same `CartridgeKit` parser. Validating a catalog never runs its games, plays its music, loads a web page, contacts GitHub or changes a library.

## Try it on a Mac

Run this from Terminal with TeleOS installed. The app can stay closed.

```sh
teleos="$HOME/Applications/TeleOS.app/Contents/MacOS/TeleOS"
"$teleos" --validate-shop --gallery
```

The command checks the included [TeleOS Game Gallery](Shops/Game%20Gallery/TeleOS-Shop.xml). To check your own shop, replace `--gallery` with the path to its folder. The source tree and test builds also include [Orbit Arcade](Shops/Orbit%20Arcade/TeleOS-Shop.xml). Use `--example` in TeleOS Checks to validate that fixture. It has three collections, two distinct packages and zero unchecked sources. Orbit Relay appears on two shelves. Its author chose two captioned pictures, a minimum recommended age of six and a short description of the controls. Orbit Pad matches a fictional vendor.

With a trusted source checkout, run these from its root. A macOS CI job can use the same command and exit status. Pass either a folder or its exact `TeleOS-Shop.xml` file.

```sh
swift run TeleOS --validate-shop "Shops/Orbit Arcade"
swift run TeleOS --validate-shop Tests/Fixtures/Shops/RemotePin/TeleOS-Shop.xml
```

Success returns **0**. A bad invocation, invalid catalog, missing local file or incompatible format prints a diagnostic to standard error and exits **64**. GitHub references are checked for syntax and conflicts only. They print as **Unchecked** until a separate reviewer verifies the revision and package. See [negative test cases](docs/TESTING.md#shop-catalogs).

To play the trusted example separately, open [Orbit Relay](Shops/Orbit%20Arcade/packages/Orbit%20Relay/site/index.html) in a browser. Press Return once, move right, press twice, move right and press three times. Try Escape to pause. The game works from disk and needs no installation.

## Where files live

| Location | Owner and purpose |
| --- | --- |
| `Shops/` | Reviewed sources. Player builds include only the official Game Gallery and its listed resources. Orbit Arcade is for development and tests. |
| `MyShops/Projects/<name>/` | One independent developer working tree per shop. Put its manifest at the root. |
| `MyShops/Subscriptions/` | Local subscription records with the selected sources, accepted identities, visit state and a backup of each local shop’s XML. |
| `MyCartridges/` and `MyControllers/` | Independent games and controller profiles. A listing never installs a package. |

A checkout-linked app uses the checkout for personal folders. A portable app uses `~/Games/TeleOS/`. Bundled shops live under `Contents/Resources/Shops/` in either app. The parent repository tracks only `MyShops/.gitkeep` inside the personal shop folder. Keep each project’s Git history inside its own folder. Check its Git root before staging, and never add the project to the parent.

Keep replaceable catalog and media caches in a per-source area under the user’s Library/Caches. Keep approved installation receipts separately in the console’s preferences. Neither belongs in a shop checkout. The validator and snapshot types below keep data in memory and write none of these files.

## Write the manifest

Use the exact filename `TeleOS-Shop.xml` at the top of the shop. This smaller version of Orbit Arcade works alongside the [example files](Shops/Orbit%20Arcade).

```xml
<?xml version="1.0" encoding="UTF-8"?>
<shop format="1">
  <id>local.orbit-arcade</id>
  <name>Orbit Arcade</name>
  <publisher>TeleOS Examples</publisher>
  <version>1.0.0</version>
  <updatePolicy>version</updatePolicy>
  <description>A quiet puzzle among the stars and a sample controller.</description>
  <theme>
    <background>assets/sky.webp</background>
    <logo>assets/orbit.png</logo>
    <music>assets/moonglow.mp3</music>
    <accentColor>#FFC767</accentColor>
    <textColor>#FFF9E8</textColor>
  </theme>
  <collection name="Featured">
    <cartridge id="local.orbit-arcade.relay">
      <folder>packages/Orbit Relay</folder>
    </cartridge>
  </collection>
  <collection name="Controllers">
    <controller id="local.orbit-arcade.pad">
      <folder>packages/Orbit Pad</folder>
    </controller>
  </collection>
</shop>
```

Choose your own stable ID for a new shop. Use each field once unless marked repeatable. Names and values are case-sensitive. Unknown shop fields, attributes, formats or policies fail validation. Keep display fields to one line of plain text without control or bidirectional override characters. Use XML escapes such as `&amp;`.

| Field | Rule |
| --- | --- |
| `shop format="1"` | Required reader compatibility number. Only `1` is supported. |
| `id` | Required, up to 120 ASCII characters. Use at least two dot-separated labels of 1–63 characters. Start each with a lowercase letter. Digits and interior hyphens are allowed. Keep it across renames. |
| `name`, `publisher`, `description` | Required, up to 80, 100 and 480 characters respectively. These are display labels and confer no authority. |
| `version` | Required catalog revision, up to 32 ASCII characters. Use `1`, `1.0`, `1.0.0` or a comparable number with optional SemVer prerelease and build identifiers. Omit the leading `v` and leading zeroes. |
| `updatePolicy` | Optional. The catalog defaults to `version`. Also accepts `commit` or `release`. |
| `theme` | Optional. Each field in the example is optional. Colors use exactly `#RRGGBB`. Omit unavailable media. |
| `collection name="…"` | Required, repeat 1–32 times with distinct, nonempty names up to 80 characters. Names compare without case. Each collection needs at least one entry. |

### Select sources and pin a build

Keep the authored order of both collections and their entries. A collection can mix `cartridge` and `controller`. Use up to 512 references to 128 distinct sources in all. Each entry has an optional `id` attribute and exactly one source.

* `folder` points to a package directory inside the shop. Include its root manifest, required local files and any listing media. The validator reads the package directly.
* `repository` uses the [TeleOS GitHub address rules](docs/UPDATES.md). Use `https://github.com/OWNER/REPOSITORY` with two ASCII labels, up to 240 bytes in total. No credentials, custom ports, queries, fragments, encoded paths or branch links. A trailing slash and `.git` suffix are normalized.
* `commit` optionally pins a repository to one nonzero, lowercase, 40-digit hexadecimal Git commit. Use the exact reviewed revision. A missing revision or a different branch tip cannot substitute for a pin.
* `id` constrains the package to its expected stable ID. Use the appropriate game or personal controller ID rules. Include it whenever known to catch mistakes before downloading anything.

* `identity` can further constrain a GitHub source. Use positive decimal IDs, for example `<identity owner="123456" repository="654321"/>`. The console checks both against GitHub. These fields confer no permissions.
* `subdirectory` selects a single package in a larger repository. Supply a pin and ID. Put the manifest in that folder and all playable content under it. Installation exports only that folder. The repository still has to meet the normal transfer and file limits.
* `label` (80 characters) and `note` (240) supply plain fallback text for a slow or unavailable listing. Package metadata takes precedence.
* For a pinned listing with an ID, use up to eight `<preview src="docs/screen.jpg" caption="Two pilots on the starting grid."/>` elements. Paths start at the repository root. These stills are only a fallback when the developer supplies no screenshots. The same source must have consistent listing details across collections.
* Pin a package with a numeric `version` so the console can compare curated updates, even if its direct GitHub installs normally use commit alerts. The next approved pin must also advance the same Git history. An upstream change by itself never moves the playable build. An unpinned listing uses the developer’s normal [update channel](docs/UPDATES.md#package-update-policies).

This [synthetic pin fixture](Tests/Fixtures/Shops/RemotePin/TeleOS-Shop.xml) demonstrates the syntax. Replace both the URL and commit with your own reviewed values.

```xml
<cartridge id="studio.puzzle">
  <repository>https://github.com/example/puzzle</repository>
  <commit>0123456789abcdef0123456789abcdef01234567</commit>
</cartridge>
```

Repeating an exact folder or equivalent GitHub address shares one package across shelves. The first placement wins within a shelf. The kind and pin must agree everywhere, including whether a pin is present. All supplied IDs for a source must agree. Two unrelated sources claiming the same ID conflict, including when a package’s ID becomes known later. A matching ID on a player’s machine grants no right to replace it. Compare its actual origin and receipt, and flag forks and unknown origins for review.

### Choose a shop description, cover and screenshots

These optional elements go inside a `cartridge` or `controller` entry in `TeleOS-Shop.xml`. You can use any of them separately. For example, a shop could provide a short introduction and its own images for a game it hosts in a folder.

```xml
<cartridge id="studio.puzzle">
  <folder>packages/Moon Garden</folder>
  <genre>Garden puzzle</genre>
  <description>Turn the mirrors to bring moonlight to the flowers.</description>
  <cover src="art/garden.webp" mode="fallback"/>
  <screenshots source="shop">
    <screenshot src="art/pond.jpg" caption="Aim the first mirror across the pond."/>
    <screenshot src="art/bloom.jpg" caption="Watch the garden open after dark."/>
  </screenshots>
</cartridge>
```

* **Description and genre** replace the displayed text in this shop, up to 480 and 40 characters respectively. Omit them to follow the developer’s listing. Keep the title, developer, controls, player count, requirements, age guidance and version in the package. Shop text cannot change the software or its permissions.
* **Cover** uses a still image in the shop. The default `mode="fallback"` lets a developer update their artwork independently. It fills a missing cover, including before the first online preview. Choose `mode="override"` to show the shop’s cover in preference to the author’s and skip the separate default-branch artwork request. Neither changes Home or the installed files.
* **Screenshots** replace the entire set for that listing. Supply one to eight distinct image paths in display order, each with a plain caption of up to 160 characters. With `source="shop"` (the default), files live under the shop root and travel with the catalog. With `source="repository"`, use paths from the root of the listed GitHub repository at the exact `commit`, even for a package in a subdirectory. Supply both a pin and package ID. TeleOS fetches those images on demand and caches them. See [the Gallery’s examples](Shops/Game%20Gallery/TeleOS-Shop.xml).
* Use the older `preview` elements only for fallback stills. Do not combine them with `screenshots`, including across shelves. Repeated entries may omit fields but any values supplied for the same field must agree. Use the [media limits](#paths-media-and-bounds) and check redistribution rights before including someone else’s work.

### Independent developer access

Independent developers are welcome to sell their games through their own shops or work with a shop that accepts outside titles. See [commercial use](COMMERCIAL-USE.md). A repository listing can link to one developer-operated flow. Choose `purchase`, `age-check` or `account`. This optional example links to an account page.

```xml
<cartridge id="studio.puzzle">
  <repository>https://github.com/example/puzzle</repository>
  <access type="account" url="https://games.example.com/account"/>
</cartridge>
```

Use a plain public HTTPS address with no credentials, port, query, escapes or fragment. Never put a token or personal data in a catalog. TeleOS shows the destination and asks before opening the system browser. The player returns to TeleOS to check access. The developer’s service handles payment or verification and must enforce entitlements separately, for example through GitHub repository access. A public GitHub download is still public. There is no callback into the console, embedded checkout or automatic entitlement. No link bypasses normal review and consent.

## Official TeleOS Game Gallery

The [official shop](https://github.com/someone-in-texas/TeleOS-Game-Gallery) currently features games made by the TeleOS development team only. All official games are free. There is no purchase, account or age verification step. The team follows a [maintenance checklist](https://github.com/someone-in-texas/TeleOS-Game-Gallery/blob/main/MAINTAINERS.md) for source identity, reviewed revisions, media rights, installation, access and playability.

The [bundled snapshot](Shops/Game%20Gallery/TeleOS-Shop.xml) contains the theme, catalog, credits, fallback covers and four screenshots of Sustain. The other listings load selected images from their reviewed repositories. A game already bundled with the console remains playable from its listing. The catalog can also pin a game in a repository subdirectory.

TeleOS verifies the included bytes and the [console’s source definition](Sources/CartridgeKit/GameGallery.swift). Refreshing or adding the Gallery checks the public GitHub address, numeric owner and repository IDs, branch and accepted history. A changed owner or recreated repository fails verification. The last good catalog remains available. Copying the XML, publisher name or artwork never gives another shop the official seal or permission to install.

When updating the bundled snapshot, review the approved public revision and copy only the catalog, its source moves, notice, three theme assets and referenced shop-owned images. Keep earlier catalog XML bytes with their exact revisions and digests in `Shops/GalleryHistory.json`. Check the allowlist in `scripts/build.sh`. Update the commit and hashes in the source definition and adjust the tests for intentional listing changes. Run `--validate-shop --gallery` against the new build to confirm the shipped snapshot offline. Use the Gallery’s separate upstream check for live public availability.

## Move a listed game

When a game moves to another GitHub repository or folder, keep its ID and change **every** placement to the same destination. Give the catalog a new version. Include the new numeric identity and the reviewed destination commit in `TeleOS-Shop.xml`. Leave the manifest at format 1. Put this separate `TeleOS-Source-Moves.xml` beside it in the **same commit**.

```xml
<sourceMoves format="1" shop="studio.shop">
  <move id="studio.stars" kind="cartridge">
    <from url="https://github.com/studio/old" owner="11" repository="31" subdirectory="Games/Stars"/>
    <to url="https://github.com/studio/stars" owner="11" repository="32"/>
    <reason>Stars moved to a separate repository.</reason>
  </move>
</sourceMoves>
```

Here the new game is at the repository root. Omit `subdirectory` for a root. Use the actual numeric GitHub owner and repository IDs at each end. Write a single declaration per move, even when several shelves include the game. Keep the chain in order and append later moves so a player can skip releases. A short plain-text explanation is optional.

Validate the entire shop, then test a refresh from the old release in an isolated library. A declaration asks players to review a change. It grants no trust or installation rights. Older consoles can still parse the catalog, though they may need an upgrade to leave the previous source. Preserve subscriptions and caches. A local folder has no verified GitHub revision and cannot authorize a move.

See [TeleOS Source Moves 1](https://github.com/someone-in-texas/TeleOS-Platform/blob/main/docs/SOURCE-MOVES.md) for identity checks, limits, forward history, controller eligibility and recovery.

## Describe an item in its package

The root [cartridge.xml](CARTRIDGE-SPEC.md) or [Controller.xml](CONTROLLER-SPEC.md) remains authoritative. The validator uses the regular package rules, including the restrictions for personal drivers. A game supplies its own developer, description, players, genre, controls, network policy and log reference. The shop checks that the HTML entry and any log exist. It never opens them to make a preview.

Both package formats support one optional, nonempty `shopListing` directly inside the root element. Here is part of the [game example](Shops/Orbit%20Arcade/packages/Orbit%20Relay/cartridge.xml).

```xml
<shopListing>
  <icon src="cover.webp"/>
  <screenshot src="orbit.jpg" caption="Line up the first satellite with the sun on the left."/>
  <screenshot src="relay.jpg" caption="A continuous beam reaches the moon when every satellite is in place."/>
  <minimumAge>6</minimumAge>
  <requirement>Keyboard, mouse or one standard controller</requirement>
  <detail name="Session length">About a minute</detail>
  <detail name="Pace">No timer or penalties</detail>
</shopListing>
```

| Optional field | Meaning |
| --- | --- |
| `icon src` | One still image chosen for the shop. A game falls back to its regular cover. |
| `screenshot src caption` | Up to eight still previews in order. Use distinct paths and a required, descriptive caption of up to 160 characters per image. |
| `minimumAge` | One recommended minimum age in years, an integer from 0 through 99 without padding. Omit it for no recommendation. This is advice from the developer. |
| `requirement` | Up to eight lines of 160 characters each. Describe devices, player needs or other requirements. |
| `detail name` | Up to eight entries. The name is at most 48 characters and the value at most 160. |
| `developer`, `description` | Only inside a [controller listing](Shops/Orbit%20Arcade/packages/Orbit%20Pad/Controller.xml). Up to 100 and 480 characters respectively. For games use the existing root fields. |

Leave unknown information out. Plain package readers check the listing declaration without loading the media. A shop validates those files in the same package snapshot. A controller can still be imported as XML alone.

### Require a TeleOS version

Both games and controllers may declare one plain child of the package root, alongside `shopListing`.

```xml
<minimumTeleOSVersion>2.0.0</minimumTeleOSVersion>
```

Omit this when the package has no minimum. Use a [numeric package version](docs/UPDATES.md#package-update-policies) without a leading `v`. TeleOS compares numeric components and prereleases, ignoring build metadata. This value is independent of `minimumAge` and of the shop version. Set it in the actual package manifest. A curator cannot lower it.

When the console is older, the listing and screenshots remain visible. TeleOS locks installation and shows **Settings → Updates** with the required version. A higher requirement in a new build locks only that update. The earlier installation still plays or maps controls. A compatible console can review and install the new build. Older console readers may ignore an unfamiliar field, so keep the package’s own compatibility checks as well.

### Refresh cover art without republishing a shop

For a shop using the developer’s cover or a fallback, update the icon in the game or profile repository’s default branch. Keep the same package ID, path and GitHub identity. For a pinned game the console reads the accepted metadata first, then checks only the current cover from the same source. An invalid replacement leaves the last good image in place. The title, version, requirements, developer log and executable still come from the reviewed build. Screenshots follow the shop’s choice above.

Private caches under the Mac user’s Caches directory separate libraries and sources. The preview store limits each source to 128 MiB and 256 files. The Home screen schedules a local read without waiting for disk or GitHub. With **Settings → Shops → Automatic shop checks** enabled, a daily pass can refresh two stale catalogs and up to four covers from the first collection of a recently used shop. Up to two entries load together. Opening a detail page loads its screenshots and plain-text log on demand. After a TeleOS version upgrade, an enabled shop check can run early. Use **Y** on a shelf or **⌘R** to refresh manually. Closing the shop or starting a game cancels outstanding preview work.

## Design a theme

Choose a recognizable logo, background, text color and accent for the native layout. Use the [example theme](Shops/Orbit%20Arcade/TeleOS-Shop.xml) for a small catalog and the [official theme](Shops/Game%20Gallery/TeleOS-Shop.xml) for a wide illustration. The logo fits inside a square. A background fills the viewport from the center. Leave the title area on the left uncluttered and place essential information in the listing. Test portrait art and a narrow window. The console can adjust dark colors to preserve contrast. High contrast, Reduce Motion, the native focus outline and permission dialogs belong to TeleOS.

Music is optional. Keep the end of the loop seamless and the level comfortable next to Home. TeleOS fades between tracks, applies the Home music level and remembers the player’s mute choice per shop. A shop without usable music stays quiet. Missing optional fields use system defaults. Invalid supplied files fail validation and a failed refresh preserves the last usable snapshot.

The [media limits](#paths-media-and-bounds) apply before rendering. Use captions that describe what the player can try. The detail view preserves the full screenshot at its natural aspect ratio. Only the small thumbnail is cropped. Export gameplay to the edge of the source image, without letterboxing or a frame.

## Controller installation

### Trust a shop for games

The verified TeleOS Game Gallery starts trusted. Every manual addition, including a local folder or a previously removed Gallery, starts with **Trust this shop for game installs and updates** unchecked. Choosing it requires a separate warning and **Trust Shop** confirmation. Use **Settings → Manage Shops** with a keyboard or mouse in a normal window to grant or withdraw trust later. Revocation works offline.

* Trust is a player preference for one library, source, catalog ID and update policy. GitHub sources bind the repository address, numeric owner and repository IDs and branch. Local sources bind the selected folder path. Consider who can change the files there. Only the verified Gallery identity qualifies for the default. XML, artwork, cached previews and names cannot grant permission.
* Trust covers present and future game listings without an external access step. Games run code when opened and may use HTTPS. Anyone holding a controller can select **Install** or **Update** on an eligible game. The native confirmation displays the game, version and network access. It starts on **Cancel**. Move right and press **A** on the initiating controller to proceed. **About** still shows the source.
* Each confirmation binds the displayed game, catalog and installed copy. The installer checks the live catalog, exact package, source history, permissions and staged files before activation. A held button, another controller, switching input, changing display mode or losing the connection cannot approve it. Close any suspended game and let pending screenshots finish first.
* A pinned update follows the original shop and subdirectory. An unpinned GitHub listing keeps its developer channel and needs a matching installation receipt and version offer. Local folder games install as independent copies. Trust never overrides compatibility, an external access step, a changed source or local edits. Manual imports, controller profiles, system builds and Settings updates keep their own reviews.

### Approve one version

For a verified GitHub shop, **Pad installs** can grant narrower access. It starts with an empty list. Choose **Approve for Pad** on a compatible pinned game or mapping without an external step and review its exact source in a window. This permission binds both revisions, identities, package kind, ID, version, path, manifest, network access and any release tag. A new revision needs fresh approval. **X** shows the full sources on the controller confirmation.

**Revoke approval** removes one grant. **Revoke pad** clears these individual grants. They are independent of game trust and cover new installations only. Removing a shop clears both permissions without deleting installed packages or saves.

## Wishlist

**X** or **I** saves or removes a listing from a shelf or its details. From the shop selector it opens the private list. The list stores up to 1,024 bookmarks per library, including the display name and source fingerprints. Opening it uses local catalogs only. A removed listing remains visible as unavailable until it returns or the player removes it.

An identical GitHub source, subdirectory and package kind can appear in multiple shops as one wish. Verified owner and package identities must still agree. The original shop takes precedence while available. A folder listing stays with its own shop. A wishlist match can never change installation permissions, pins or update sources.

## Paths, media and bounds

* Resolve theme, folder and shop-owned media paths relative to the shop. Resolve images from `shopListing` relative to the package manifest, even when a game’s web root is `site/`. Match filenames and case exactly. Use ordinary relative names with forward slashes, at most 1,024 UTF-8 bytes, 64 components and 255 bytes per component.
* No empty components, leading or trailing spaces, components beginning with `.` or `~`, absolute paths, URL escapes, backslashes, `:`, `?`, `#`, `%`, control characters, links or special files. Use ordinary directories and single-link regular files. A cartridge can still declare its own runtime root as `.`.
* Use single-frame PNG, JPEG or WebP with a matching extension, up to 4 MiB per image, 4,096 pixels per side and 8,294,400 pixels per image. The same limits apply to a game’s cover, including embedded cover bytes. Use captions for still previews. No video, SVG, HTML or remote media.
* Use a local MP3 or PCM WAV for music, mono or stereo at 8–96 kHz. Limit it to 180 seconds and 12 MiB. Format 1 uses the Mac audio reader for these two formats. Ogg and playlists are unsupported.
* Budget **32 MiB of media and 80 million pixels** across a snapshot, including carried-forward packages. Repeated uses of a file within one package count once.
* Use UTF-8 XML 1.0. Keep the shop manifest within 256 KiB, each cartridge within 8 MiB, each controller within 64 KiB and all package manifests within 16 MiB. Limit each document to 16 levels, 4,096 elements and comments combined, 32 attributes per element and 64 UTF-8 bytes per element or attribute name. Use an optional short XML declaration. Omit namespaces, DTDs, entity declarations, CDATA and processing instructions.
* Themes are data. A shop cannot register another shop, claim official status, request execution, grant access, install a package or change the source of an installed copy.

## Refresh and arrivals

The format number controls compatibility. The catalog version controls catalog changes. Each package keeps its own software version and [notification policy](docs/UPDATES.md#package-update-policies). Bump the catalog version when changing shelves, copy or local art under the default policy.

| Accepted catalog policy | Eligible change |
| --- | --- |
| `version` | A strictly higher numeric version. `1.9` comes before `1.10`. Build metadata alone is silent. |
| `commit` | A different verified commit on the accepted source. A local folder without Git evidence uses a change in the shop XML bytes, so rename changed assets in the manifest or bump its version. |
| `release` | A higher stable, published release matching the catalog version and exact reviewed commit. Recheck the previous tag before accepting a new one. This needs separate GitHub review, even if the XML validates offline. |

`ShopCatalog(at:)` builds a read-only snapshot. For a GitHub entry, supply a separately verified `GitHubRelease` and its exact staged folder to `resolving(_:at:)`. The caller must verify the remote owner, repository, branch, ancestry, tag when applicable, and staged commit. The catalog checks the listing against the reviewed source and the full local package, including the manifest digest. A package’s own upstream link cannot redirect that review.

For a `version` shop, raise the catalog version whenever the XML, the shop’s own theme files or bundled listing metadata and previews change. TeleOS keeps the accepted catalog available for browsing if the live files change without a new version. It pauses installations from that changed catalog until you publish the new version or restore the original files. Changes to unrelated files and [cover updates in an independent repository](#refresh-cover-art-without-republishing-a-shop) need no new catalog version.

`ShopSubscription` holds the accepted snapshot in memory. Call `refresh` with a fully staged candidate. Source, owner, branch, shop ID or policy changes require fresh review. Verify a new or changed pin on an existing listing before switching. On validation failure, unavailable files, an ineligible revision or failed source review, keep the last valid catalog, its media and visit history. A failed fetch leaves that snapshot in use. A missing cached snapshot can be restored from the exact accepted commit after verifying the source and ancestry. An unrelated README commit under the version policy cannot silently replace it. A cached local manifest is sufficient for browsing. Installation also checks the live manifest and the selected local artwork.

Removing a source releases its cached media when the prior snapshot is discarded. The subscription keeps the source’s kind, known ID, pin and revision evidence to catch conflicts if it reappears later. After 4,096 distinct historical sources, accepting another requires a fresh catalog review.

`collectionRevision` is a digest of the sorted, distinct package kinds and sources across the shop. Reordering, repeated placements, renamed shelves, artwork, version changes and pin changes alone leave it unchanged. `arrivals` lists sources added since `markVisited()` in current display order. The initial catalog starts visited. Removing an entry alone creates no arrival. A catalog refresh never sets an installed software badge or a game’s unread dot.

TeleOS remembers **Get notified about updates** for each shop in the player’s library. It starts on. Turning it off hides that shop’s automatic arrival alerts on Home. The **New arrivals** shelf and software update checks still work. **Mark as unread** sets a one-time Home reminder without changing which listings are new. A visit or **Mark as read** clears the reminder. The shop manifest cannot set these preferences.
