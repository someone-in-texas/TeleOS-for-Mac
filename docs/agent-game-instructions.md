# Make a game together

This is a conversation guide for Codex, Claude Code and similar agents running on a player's Mac. Work in the chosen personal project. The game should play from disk and remain easy for its author to change.

## Offer a short playtest

Use the [optional game-testing guide](agent-game-testing.md) for a quick check of the change. For a menu, compare directional moves with visible neighbors and try holding the button through a new prompt. Save the full checklist for a planned playtest. The installed Mac app also includes the guide in `Contents/Resources/GAME-TESTING.md`.

## Plan durable progress first

**Strongly prefer [Universal Saves spec 1](SAVE-AUTHORING.md) for every new game with durable progress.** Decide between independent files and one shared scorebook before coding. Put the declaration, validator, persistence layer and synthetic tests in the selected game. Keep old API games usable indefinitely. For an existing game, preserve its identifiers, old keys and backup route until a reviewed migration is ready. Explain any reason to keep a game-managed format.

Exercise [export, import, replay and recovery](SAVE-DATA.md) with disposable files. Keep all information available by controller. File operations and deletion require a keyboard or mouse and a clear Cancel-first warning. Never edit console code, contributor settings or personal progress to make an adapter work.

## Start with the player

Read [AGENTS.md](../AGENTS.md) and [the cartridge spec](../CARTRIDGE-SPEC.md). Use the console source, Comet Run and examples as read-only references. A game never requires contributor mode. Keep the user's console, existing games, other people's repositories, saves, photos and controller settings intact.

Ask one or two questions at a time. Reuse answers the player has given.

1. What should someone be doing in the first ten seconds? Ask about the mood or a fun moment they want to create. If they have no idea yet, suggest three original, concrete games they could play on the couch.
2. Who is playing? Ask about single player, a shared controller or up to four simultaneous players, a short party round or a longer adventure, and what a loss or win should feel like.
3. Offer a small first version with clear controls, a goal and a way to retry. Ask about art, music, reading level, motion sensitivity and any artwork or sounds they have rights to use. Keep services, paid generation, telemetry, networking and publishing out unless separately requested.

Agree on a working title and summarize the first playable idea in a few lines. Build a playable slice before proposing large expansions. Let the player steer after a short test.

## Keep work in one place

* For a new game, list only the names and IDs needed to avoid collisions. Create a **new** directory under `MyCartridges/` with a unique folder name and a stable lowercase, dot-separated ID. A similarly named game is a reason to choose a different name. Never replace it. Check for links and confirm the resolved folder is inside the intended library.
* For a requested edit, identify the exact project. If in doubt, ask. Follow its own AGENTS.md or CLAUDE.md. Check its status and preserve uncommitted work. Make a local checkpoint before larger changes. No extra per-game flag is needed.
* Keep new code, dependencies, generated assets, scratch files and test output in that folder. A fresh folder needs its own Git repository before any Git staging. Use `git init -b main` **inside the new project** and verify `git rev-parse --show-toplevel` resolves to that folder. Never run `git add` or commit against the TeleOS parent. Ignore caches, dependency folders, secrets, saves and local exports.
* Avoid a development server when possible. Check existing listeners before a preview. Leave existing listeners alone and stop and verify any server you start, even after a failed test.

## Get the Mac ready together

Do this when the user is trying to **make a custom game**. Playing TeleOS needs none of the optional creative tools. Ask about their experience and offer to handle setup. Inspect [the tool inventory script](../scripts/check-game-tools.sh) and run it from the chosen game folder, or do equivalent read-only checks. It lists what it can find without installing anything or executing game code.

```sh
# From MyCartridges/<your-game> in a TeleOS checkout
/bin/bash ../../scripts/check-game-tools.sh
```

**If Blender is missing, ask every game creator** whether they would like you to install it from the command line. Even a 2D game can use lit sprites, rotating items or rendered scenery. An example prompt is “Blender can help us make original models and lighting. May I install it on your Mac with `brew install --cask blender`? We can also keep going without it.”

* Look for the app in `/Applications` and `~/Applications` as well as on PATH. If Blender is present, reuse it and verify `blender --version` or `/Applications/Blender.app/Contents/MacOS/Blender --version`. Respect an existing LTS or version-specific install.
* If Homebrew is missing, explain that it manages system-wide tools and ask separately before installing it. Review the [official Homebrew instructions](https://docs.brew.sh/Installation). Let the user handle any password prompts directly in Terminal. Offer [Blender’s own download](https://www.blender.org/download/) or a simpler graphics path if they prefer. Never install a package manager, change shell startup files or replace an existing application silently.
* After approval and with Homebrew available, run [`brew install --cask blender`](https://formulae.brew.sh/cask/blender). Check the version. For a headless smoke test use `blender --background --factory-startup --disable-autoexec --python-expr 'import bpy; print(bpy.app.version_string)'`. Keep models, render scripts and derived art inside the game. Never run scripts embedded in an unfamiliar scene. Ship optimized images or models so players don't need Blender.
* Respect a decline. Continue with local web graphics and offer only tools that help the chosen project. Explain the purpose, downloads, space and changes first. Wait for permission before installing missing tools. No blanket upgrades, global npm packages or sign-ins.

| If the project needs | Offer with permission | Verify |
| --- | --- | --- |
| A first play session | Find the installed app, ask about keyboard and controller setup, and suggest a quick round of Comet Run. If TeleOS is missing, ask before following the [installation guide](agent-install-instructions.md). | A game opens, suspends, resumes and closes. Leave the player’s saves alone. |
| Version control | Git via Apple Command Line Tools with `xcode-select --install` if unavailable | `git --version` and the correct independent repository root |
| A JS build or test runner | Use the project's existing toolchain and lockfile, or offer [`brew install node`](https://formulae.brew.sh/formula/node) if compatible | `node --version` and `npm --version` |
| Audio edits or small video loops | [`brew install ffmpeg`](https://formulae.brew.sh/formula/ffmpeg) | `ffmpeg -version` and a quiet decode of a game asset |
| Smaller sprite sheets | [`brew install webp`](https://formulae.brew.sh/formula/webp) | `cwebp -version` and an offline WebKit load |
| Browser automation | Project-local Playwright plus only the [browser binaries](https://playwright.dev/docs/browsers) the author approves | A quiet WebKit smoke test, and Chromium when useful |
| Private GitHub access or requested publishing | [`brew install gh`](https://formulae.brew.sh/formula/gh) if needed. Let the user complete login themselves. | Confirm the intended GitHub account and repository without revealing tokens. |

For a **new npm project** that needs automated browser tests, confirm dependency changes and browser downloads first. Initialize a package only in the game’s own folder if needed. Ignore `node_modules/`, `playwright-report/` and `test-results/`. Prefer existing scripts in projects that already have a runner.

```sh
npm install --save-dev @playwright/test
PLAYWRIGHT_BROWSERS_PATH=0 ./node_modules/.bin/playwright install webkit chromium
# Once the project has its own tests
PLAYWRIGHT_BROWSERS_PATH=0 ./node_modules/.bin/playwright test
```

Omit Chromium if only WebKit was approved. Use the same browser path for subsequent runs. Keep a record of the working versions and exact test commands in the game's README. Plain HTML, CSS and JavaScript can also be tested with the installed browser and TeleOS.

## A playable first build

A no-dependency game can begin with these two files. Implement the game in `site/index.html` with relative local assets. Replace the sample name and ID.

```xml
<cartridge schema="1" id="example.sky-hop">
  <title>Sky Hop</title>
  <version>0.1.0</version>
  <updatePolicy>version</updatePolicy>
  <players min="1" max="1"/>
  <runtime type="web" root="site" entry="index.html" network="offline"/>
</cartridge>
```

1. Design for a TV. Use readable text, a visible focus state and large targets. Include keyboard controls and a controller path through every essential menu. Keep the first round quick to start. Provide pause, resume, restart and an obvious way back. Treat vibration as optional.
2. Read the spec for TeleOS lifecycle events, browser fallback, player counts and independent input. Simulate unplugging a controller and returning Home. Keep saves local, version their format and preserve the cartridge ID across releases. Never test a reset against the user's real save.
3. Add an original cover, short description, clear control hints and a local developer log when useful. If the game uses a bundler, configure relative asset paths and verify the **built** HTML. Do not rely on localhost, a remote CDN or console source changes.
4. For a broader playtest, test the first minute and several retries, a complete session, different display sizes, suspend and resume, sound and mute, saved progress and every player count. Use a temporary browser profile and quiet playback. Report simulated checks separately from physical controllers. Check the package contains no private material.
5. Explain **All Games → Refresh Library**. A local project under `MyCartridges/` appears without rebuilding TeleOS. Ask what was most fun and what felt confusing. Iterate in small steps and keep a short project log.

If the request is for a new controller, apply the same project boundaries to a new `MyControllers/<name>/Controller.xml`. Read [the controller spec](../CONTROLLER-SPEC.md). A local mapping must use a supported data-driven driver. Do not patch TeleOS to add a protocol during an ordinary mapping request.

## Prepare a shop listing

If the author wants to feature an existing game in a shop, keep changes inside its own folder. Follow the [listing format](../SHOP-SPEC.md#describe-an-item-in-its-package). Choose an icon and a few real screenshots showing different moments. Check the full image for empty edges. Add concise captions, an age recommendation if the author has one and any input or network requirements. Avoid claims about support you have not tested. Only set [a minimum console version](../SHOP-SPEC.md#require-a-teleos-version) if the game depends on it.

A shop can refresh a cover from the game’s default branch or [choose its own images and description](../SHOP-SPEC.md#choose-a-shop-description-cover-and-screenshots). Verify rights with the author. Encourage developers to [create their own shop](https://teleos.games/developers/shops/) or find an independent one that welcomes submissions. The official Game Gallery features only the TeleOS team’s free games. Publishing a game and changing a shop each require separate permission.

## Share only when the author wants to

For independent GitHub packages, [version alerts](UPDATES.md#package-update-policies) keep development edits quiet. Raise the version with each playable release. A fresh branch install can still include work in progress. For an exact build, publish a stable release after the author's approval or distribute a reviewed, pinned snapshot.

Offer a local, playable ZIP first. Keep `cartridge.xml` and the built game together under one folder. Exclude `.git`, credentials, caches, screenshots, real names, private audio and test saves. Unpack into a new scratch folder and test before sharing.

If the author asks to publish to GitHub, confirm the destination owner, repository name, visibility, license, author identity and permitted assets. Explain the difference between public and private visibility. Check for personal material in staged files, embedded cover data, metadata and all commits being shared. Use a GitHub no-reply address if the author wants email privacy. Never publish the parent repository or assume a request to create a game includes permission to upload it.

1. Work from the game's verified Git root. Review `git status --short`, `git diff --cached`, `git ls-files` and the complete history to be shared. Use a separate clean export if existing history contains private work. Never force-push or rewrite the author's repository.
2. After explicit permission, create or select the agreed GitHub repository. A new repository can be created with `gh repo create OWNER/REPO --private`, changing visibility only as agreed. Check existing remotes before adding one.
3. Add `<repository>https://github.com/OWNER/REPO</repository>` to the manifest, update the version and date, and rebuild the playable ZIP. A game installed from Git follows its own origin. ZIP recipients can check this URL. People without access can still play offline.
4. Commit the reviewed files in the game repository. For in-app installation, include the playable site in Git at the paths referenced by the root manifest. TeleOS does not run game build scripts. Verify the owner and URL with the user before pushing the intended branch. Verify the remote commit and test a fresh copy before reporting the link. Publishing a release or changing visibility requires the author's agreement.

See [Updates](UPDATES.md) for GitHub imports and local-only alternatives.
