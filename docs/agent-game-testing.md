# Optional game testing with a coding agent

Use this guide for one TeleOS cartridge. Pick the smallest pass that answers the author's question. A short iteration should stay short. These checks are optional, and the author can ask for more or less.

> Playtest the change I just made. Use the quick pass in the TeleOS game-testing guide. If a menu changed, check every direction around the changed controls using the visible layout. Tell me what you actually tried, what broke and what still needs a real controller. Leave unrelated files and real progress alone.

## Pick a pass

| When | What to do | When to stop |
| --- | --- | --- |
| Making a quick change | Default to one short run of the changed path. Check a nearby case and the way back. Use an existing focused test if it helps. | Aim for about a minute. Report any blocker or remaining doubt and hand the build back for play. |
| Finishing a feature | Add the relevant sections below. Try a normal case, a boundary, an interruption and recovery. | Stop when the affected flows work or a reproducible issue explains the failure. |
| Preparing a playtest or release | With the author's agreement, use the full applicable list on the packaged game. Include a fresh start, an upgrade and a full session. | Summarize coverage, bugs and hardware gaps. Mark anything irrelevant or unavailable. |

Follow the project's instructions and the author's testing preferences. A color change might need just one visual comparison. An audio edit might need one playback and a mute check. Skip unrelated suites, long simulations, browser downloads and package builds during quick work. Report a problem promptly if a deeper investigation would interrupt iteration.

Use the chosen game project and disposable progress. Use an isolated browser profile or a designated test library when available. Keep temporary files inside the project. Preserve other games, installs, saves, receipts, settings and credentials. Ask before installing tools, changing a library, sending data or publishing. A request to test a game gives no permission to change TeleOS. If a tool or device is missing, do what is possible and name the gap. Do not mark a physical test passed from source inspection or simulated input.

## Quick pass

1. Start at the nearest useful point. Check the changed behavior and one likely failure. Look for missing assets and new errors.
2. For a menu edit, enter with a controller or simulated pad. Leave the pointer still. From the changed control and its immediate neighbors, try each relevant arrow, reverse it and check the landing. Activate once, cancel and reopen. If the action opens a prompt, [hold through the transition and try rapid taps](#catch-accidental-presses-across-screens). The question should stay visible and wait for a fresh press.
3. For a gameplay edit, play the changed moment, retry once and leave cleanly. For a save edit, use a fictional slot and check it after a cold reopen.
4. Give the author the shortest useful result. Include the path to reproduce a failure. Save broader coverage for when it helps.

## Check controller menus against the screen

A keyboard test alone can miss a broken controller path. Use the actual gamepad handling code. Include the title screen, pause, settings, remapping, player selection, dialogs, shops, tabs, level grids, scrolling lists, results and retry screens that the game offers.

1. **Predict the landing before pressing.** Pause on the rendered layout. Identify the highlighted control, the enabled choices visibly above, below, left and right, and any group boundary. Use visible rectangles or a screenshot. Keep the expected result independent of the game's navigation table, DOM order and array indices.
2. **Try one press at a time.** Starting from the same control for each direction, tap, release and let the UI settle. Right should normally reach the nearest aligned item on the right. Down should stay in the same column when possible. Prefer a neighbor that overlaps the current row or column over a diagonal jump. Reverse the move and check the return. Record the actual highlight and what activation would do.
3. **Check edges deliberately.** Test corners, gaps, disabled or hidden choices, short last rows, offsets and unequal button sizes. At an edge, stay put or follow a clear, consistent wrap or pane rule. Verify the route into and out of sidebars, tabs and scrollable panes. A slider can consume Left and Right if the UI makes the exit obvious.
4. **Follow focus through changes.** Open a dialog, expand a row, dismiss a popup, remove an item and change a filter. A modal owns all navigation until it closes. Restore the initiating control or a sensible visible neighbor. Never let the same press open a dialog and accept it. A risky action should start on the safe choice.
5. **Stress the controls.** Test the D-pad and stick separately. Try a quick tap, a long hold, a diagonal, a reversal and a return to neutral. Check for repeats, skipped choices, drift, stale pointer hover and double activation. Switch between mouse, keyboard and pad. Unplug and reconnect while a control is held.
6. **Repeat where the layout changes.** Exercise a narrow window and full screen, text size, longer labels and dynamic lists. Follow focus beyond the first and last visible rows. Ensure the selected item scrolls fully into view. In a full pass, start at each enabled control and check every direction. Confirm every essential action is reachable from the initial focus and has a way back.

For example, in this uneven grid, begin on **Sound**.

| Left column | Middle column | Right column |
| --- | --- | --- |
| Play | Options | Help |
| Video | **Sound** | Controls |
| Back | | |

Right should reach **Controls**, Left should reach **Video** and Up should reach **Options**. Decide what Down should do at the missing cell. Document the intended behavior and verify it stays predictable. If Right lands on Help, report the layout, starting focus, input, expected neighbor and actual result. Check the same step after a fix.

For repeatable tests, store a small table of expected moves in the game project. Capture the highlighted control before and after one press. Include layout variants and a check that no essential control is unreachable. Use the visible highlight for canvas games and check that the visual focus and the activation target agree.

## Catch accidental presses across screens

Try this any time one action can open another interactive screen. A common failure is pressing through dialogue and answering a new question before you can read it.

1. **Hold through the transition.** Hold the button that advances the final line. Keep it held past the opening animation and normal repeat delay. The question must stay visible. Neither answer, including Cancel, should fire. Release without pressing again. Releasing alone must leave the prompt open.
2. **Try fast taps.** Advance several lines quickly, then stop as the prompt appears. Try a double tap on the last line and repeat while a line is still typing. A tap meant to reveal text should only reveal it. A queued press, a key repeat or the end of a click must never choose the next answer.
3. **Read, then decide.** After the prompt is visible and input is neutral, press once deliberately. Verify exactly one response. Repeat for Back, held directions, Space or Enter, and a click or touch that lands where a new button appears. Try a second player's input if supported.
4. **Check other boundaries.** Try reward to Continue, loss to Retry, pause to Resume, returning from Home and confirmations for spending, overwriting or deleting. Try a slow frame or delayed load when possible. With synthetic data, verify no extra action, transaction, lost item or save change.

For a fix, consume the opening input, clear queued repeats and wait for release before accepting a fresh press. Keep prompts readable during transitions. A short settling interval can help with rapid taps, but a timer alone cannot protect against a held button. Avoid delaying ordinary movement or every line of dialogue. Retest normal, fast and held input.

## Broader checks to choose from

- **First minute and game loop.** Start without prior data. Can a new player discover the goal, controls and next action? Try success, failure, pause, retry, an early exit and a complete ending. Look for soft locks, unfair restarts, repeated rewards or stuck transitions.
- **Readability at a distance.** Check the actual game view in a small window and on a TV if available. Read prompts, scores, timers, maps, inventory counts and captions against bright, dark and moving scenes. Look for clipping, overlap, tiny symbols, missing glyphs, covered corners and text that vanishes too soon. Try long names, large scores and larger text.
- **Accessibility.** Check contrast and a clear focus indicator without relying on color alone. Try muted audio, reduced motion, keyboard-only play and offered assists. Check captions, alternative cues, hold and toggle options, screen reader names and focus order where supported. Avoid rapid flashing. Confirm settings survive restart.
- **Inputs and players.** Compare displayed hints with actual bindings. Test every advertised input and player count, joining, player order, independent movement, shared menus, simultaneous presses, remapping, disconnect and reconnect. Check text entry and non-default keyboard layouts if relevant. Make desktop-only actions and their return route clear.
- **Home and resume.** Suspend during action, a countdown, a modal, audio playback and saving. Resume more than once. The same scene, timer, turn and selection should return. Check that audio, rumble and simulation stop while suspended. Release held inputs and listen for duplicate sounds. Try focus loss, resizing and a full close followed by a cold launch.
- **Progress and recovery.** Use made-up data. Save, reload and compare meaningful progress, slot names and player ownership. Test empty and full slots, cancellation, interrupted writes, stale responses, unavailable storage, damaged backups and unsupported newer files. Confirm a failed load cannot silently start over. For Universal Saves, check transfer, conflicts, History, deletion and relaunch. Preserve originals during upgrades. Keep device preferences local.
- **Sound and feedback.** Check the first interaction, mute, separate volume controls, loops, rapid retries and quiet cues. Check that vibration is optional, stops promptly and never moves to the wrong controller. Gameplay should still work if audio or rumble is unavailable.
- **Performance and stability.** Try busy scenes, fast repeated transitions and a long session when warranted. Look for growing memory, frame stalls, duplicate listeners, runaway timers, lost input, rendering errors and missing assets. Compare pacing at different refresh rates when possible.
- **Packaging and compatibility.** Test the actual offline build from a clean folder. Verify manifest, stable ID, version, entry, case-sensitive asset paths, cover and control hints. Check offline behavior and denied network access. Validate with the intended edition's tools. Try each available host the author targets. Record any browser fallback separately from TeleOS.

## Report results

For a quick pass, one or two sentences are enough. For a larger pass, list the build, host, display and input used. Distinguish physical controllers, simulated input and code review. For each issue include severity, steps, expected and observed behavior, frequency and a useful retest. Keep evidence local and free of personal data. When asked to fix something, rerun the failing case and a nearby regression check. Leave release and publication decisions with the author.
