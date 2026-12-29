# Help test or develop TeleOS

Use this guide only when someone asks to contribute to a console or the shared Platform project. For installation, follow [Mac setup](agent-install-instructions.md). For game development, follow [the game guide](agent-game-instructions.md). Keep Comet Run as the bundled game.

## Pick the task

- **Report an issue.** Collect steps, expected and observed behavior, edition, version, OS, CPU and whether a physical controller was used. Remove private data. Offer a local report for review. Ask separately before submitting anything.
- **Change TeleOS for Mac.** Read [the working agreement](../AGENTS.md) and follow its contributor procedure before source changes. Use a separate development copy, a disposable account and [the Mac test guide](TESTING.md). Preserve the player’s app, settings, library and saves.
- **Work on Universal or Platform.** Check the exact requested project, its origin, branch, local changes and agent instructions. Follow that project’s development guide. Permission to work here does not authorize changes in another checkout.

## Offer Signal Bench for relevant checks

For controller, Home or resume work, explain that Signal Bench displays a simple counter. Offer to add it only to the isolated test library. A person making a game or installing TeleOS does not need this fixture or any additional repository.

1. Use the complete unmodified `contract/fixtures/Bench` folder from a reviewed TeleOS Platform revision. If no trusted copy is available, agree on the source before obtaining one. Keep the version and location for the report.
2. In the test console, use a keyboard or mouse in a window. Choose **Add Game → Add Manually…**, then the local game option and the Bench manifest. Keep the whole folder in place. Universal contributors can instead use their own development checkout’s `npm run console -- --bundle bench`.
3. Press Return twice to reach Pulse 2. Go Home with ⌘Return on Mac or Ctrl+Enter on Windows and Linux. Resume and press Return once. Expect Pulse 3. Report a reset or a missed input along with the execution mode.
4. Check persistent progress separately. Use a fictional Comet Run pilot to test suspension, quit, cold relaunch and a save round trip. See [Save Data](SAVE-DATA.md). Never use someone’s real progress or change a normal installation for testing.

## Keep game rules in cartridges

Design shared capabilities for both hosts. Keep game-specific keys, decoding and behavior in the cartridge. Check ownership and validate data in TeleOS. The installer can name the games it bundles. Keep compatibility for older packages isolated and covered by tests. See the [Platform guidance](https://github.com/someone-in-texas/TeleOS-Platform/blob/main/docs/agent-console-development.md#keep-game-rules-in-cartridges).

For an author's own game, offer the [optional playtest guide](agent-game-testing.md). A quick change usually needs just the affected path and the way back.
