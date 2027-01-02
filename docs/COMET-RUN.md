# Comet Run · Starfall Circuit

![Twin cyan trails pass through the gold ring beside Campaign, Endless, Daily Run and Quick Race](images/comet-run.jpg)

[Comet Run 5.1.0](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/tree/bdea7440bc73122929ba80ed659dadbc21ddc281) adds rings that flash blue as you fly through them, a checkered finish line and [Flight Radio](#flight-radio) with 14 race tracks. Your existing pilots, checkpoints and best ghosts carry over.

Choose **Campaign → New pilot** and give your pilot a name. In the first course, First Light, catch four rings and stay in the air for 90 seconds. A red rock in the way? Tap boost just before it reaches your ship. The shield lasts a little under a second.

![A ship earns 150 points for a perfect pass through a gold ring in First Light](images/comet-canyon.jpg)

Watch for a glint circling the hoop on a perfect pass. On the red fences, arrows point into the opening. The lit rails, overhead structures and reflections are scenery.

Your ship points farther down the track. Line up with the center of the hoop as before. Missed rings, crystals, power cells and rocks keep moving until they leave the screen. If you turn across their path after passing them, you’ll see your ship through them. You can’t collect a missed prize or take damage from a rock you’ve already dodged.

**Clearing a fence** depends on where the center of your ship crosses the gate. Once you’re through, the rails slide between the camera and your ship. You can turn toward the next prize right away. The same fence can’t hit you on its way out. On Moonwake, look for the Clean gates count to go up.

## Six pilot files

Starting with 4.1.0, Comet Run uses [Universal Saves](SAVE-DATA.md) on a compatible host. TeleOS 3.0.1 installs the game in `MyCartridges`. Look for new versions under **Updates**. To remove the game, close it and choose **Game Details → Remove from Library**. You can get it back from **Discover → Game Gallery**.

When you first open the game with readable pilots and no existing Save Data, TeleOS copies the pilots automatically. A checkmark shows how many saves were imported. If a pilot needs review, switch to a window. The original files stay in place.

Close the game and open **Game Details → Save Data** to see file sizes or move a pilot. Use a keyboard or mouse in a window to transfer or erase. A controller can browse every file. Keep a verified export before changing consoles or trying an older version.

An exported pilot carries the campaign, Hangar, records, ghost choices and any resumable flight. Your last selected pilot, general record and Quick Race results stay on the device. Playing in a standalone browser continues to use its own storage.

Each file keeps a name, stars, credits, upgrades, paint, course records, personal ghosts, an Endless best, a daily score and one campaign flight in progress. The six slots are independent. Choose **Manage files** on the pilot screen to rename a pilot or erase a file. Erasing requires confirmation and starts on **Cancel**.

| Choose a pilot | Spend credits in the Hangar |
| --- | --- |
| ![A campaign checkpoint and five empty slots](images/comet-files.jpg) | ![Ship paint and the four upgrade paths](images/comet-hangar.jpg) |

* **Name a pilot** with up to 14 characters. Type and press Return or use the on-screen keys. With a controller, A types, X deletes, + saves and B cancels.
* **Take a break** with Pause → Save & leave. Choose the same pilot and **Continue flight** to pick up in the same lane with your score, hull, items and approaching obstacles intact.
* **Autosave** runs when a course starts, every ten seconds of campaign flight, on pause, on Home and when the game closes normally. Course results and Hangar purchases save immediately. Starting another campaign flight asks before replacing a checkpoint. Other modes leave it intact.
* **Storage** is local to the cartridge in TeleOS. The [standalone game](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/site/index.html) uses the browser’s own storage. If saving is unavailable the game warns you. Keep the cartridge ID `teleos.comet-run` when updating.

## Controls

| Action | Controller | Keyboard or mouse |
| --- | --- | --- |
| Navigate, select, back | Stick or D-pad, A, B | Arrows, Return, Esc or click |
| Browse courses or paint | L / R | Left / Right or click |
| Steer | Left stick or D-pad | Arrows, A / D or pointer |
| Boost | A | Space or click on the course |
| Pause or resume | + or Menu | Esc or the pause button |
| Suspend or resume in TeleOS | Home | ⌘H, ⌘ Return or the Home key |

Player 1 flies the solo modes. To hand the ship to another controller, press Home and choose **Controllers → Change Order**. Press X on the controller you want in first position, then resume.

## Campaign

A clean pass through all 14 courses takes **32 minutes and 55 seconds** of flight time. Complete the first goal and reach the finish with hull remaining to unlock the next course. The other two stars reward a course challenge and a high score. Collect them on different successful flights if you like. Previously earned stars stay lit.

Returning from version 3? Continue your flight or take your favorite paint back out under the new Hangar lights. A version 2 pilot’s courses, records, ghosts and checkpoint move to their new positions automatically. Firefly Pass and Moonwake add six stars to that earlier campaign.

| World | Courses | What to watch |
| --- | --- | --- |
| Sunset Canyon | First Light · Meteor Alley | Follow the gold line, then use bolts and boosts to smash through rocks. |
| Ember Gorge | Firefly Pass | Fly by headlight. Choose a fork through the fireflies and boost past the red-hot rocks. |
| Aurora Fjord | Ice Dance · Whiteout | Follow sweeping crystal trails and watch for drifting ice. |
| Midnight Fjord | Moonwake | Catch the openings in the fences. Blue reflections on the ice help you see what's coming. |
| Voltage City | Rush Hour · High Voltage | Aim through fence openings for clean gates. A boost can save your hull but smashing a fence earns no gate. |
| Glow Gardens | Wild Honey · Afterglow | Sweep wide trails with a magnet, then keep a streak through moving obstacles. |
| Black Sun | Solar Flare · Event Horizon | Alternate between narrow gates and drifting asteroid fields. |
| Original five | Relay Run · Starfall Cup | Carry the same ship through five sectors for 3½ and 4 minutes. |

| Aurora Fjord | Voltage City |
| --- | --- |
| ![A gold hoop and drifting rocks on blue ice](images/comet-fjord.jpg) | ![A gold ring marks the opening between red barriers in Voltage City](images/comet-city.jpg) |
| **Glow Gardens** | **Black Sun** |
| ![Gathering a crystal trail with a magnet](images/comet-gardens.jpg) | ![Dodging rocks under an eclipse](images/comet-eclipse.jpg) |
| **Ember Gorge** | **Midnight Fjord** |
| ![Two rings ahead under the crescent over Ember Gorge](images/comet-ember.jpg) | ![A gold ring marks the opening in a red gate on the ice at midnight](images/comet-midnight.jpg) |

## Scoring and upgrades

A crystal is worth 40 points. A ring earns 100, or 150 for a precise pass through its center. Every five consecutive catches raises the multiplier one step, up to ×4. Missing a row or crashing breaks the streak. A Nova can double the multiplier again.

| Pickup | Effect |
| --- | --- |
| Purple magnet | Pulls in nearby crystals and items for seven seconds. You still steer through rings. |
| Green repair cross | Restores a hull point or awards a bonus at full hull. |
| Cyan pulse bolt | Recharges boost and breaks nearby rocks ahead. |
| Pink Nova star | Gives four seconds of protection and double points. |

Crystals, items and points earn credits even when a flight ends early. Each new campaign star adds 15 credits. The four Hangar upgrades each have three tiers costing 45, 100 and 175 credits. **Hull plating** adds hit points. **Boost drive** recharges faster. **Tractor field** widens pickup reach. **Wing jets** improve steering. Upgrades apply to new Campaign and Endless flights. A continued flight keeps the parts it launched with.

Stars unlock six more paint finishes at 3, 7, 12, 20, 28 and 36 stars. Equip a finish in the Hangar.

## Race your best

![A translucent ship marks the previous best line and the score difference appears beneath the score](images/comet-ghost.jpg)

A higher course score replaces that pilot’s ghost. The faint ship shows where you were at the same time in your best flight, and the number beneath your score shows the difference in points. The ghost can’t collect prizes or cause a crash. Toggle **Best ghost** on the pause screen.

## Other ways to fly

* **Endless** changes worlds every 40 seconds and picks new obstacle patterns as the speed climbs. Fly until the hull gives out or choose **Bank & end run** from Pause. Each pilot keeps a high score and longest time.
* **Daily Run** gives everyone the same stock ship and the same five-world route for 150 seconds. The route changes with the Mac’s local date. Each pilot can try again to improve today’s best.
* **Quick Race** needs no pilot file. Choose any world for 60 or 150 seconds. Press A on another controller during flight to join, up to four pilots. Each can collect the same prizes. A crash costs 35 points without ending the race. Each world and duration has its own local record.

The original 60-second Sunset Canyon race keeps its existing high score and classic scoring. Rings earn 100, crystals 40 and boosting through a rock earns 30. Other races add streaks, precision bonuses and pickups.

### Race together

![The Starting Grid with four pilots](images/comet-grid.jpg)

1. Choose **Quick Race** with the controller or keyboard that will lead. Pick one of seven worlds and a time. **Fly now** allows drop-in play.
2. Pick **Start together** to gather two to four pilots before the clock starts. On another controller press A to join or B to leave. A second keyboard player can join with H, steer with J and L, boost with H and leave the grid with Y.
3. Player 1 selects **Start race**. Wait for GO before boosting. The last three seconds have a separate finish countdown. Give everyone a moment to read the results, then make a fresh selection. **Fly again** keeps the crew together. **Starting grid** lets players change seats between races.

Look for the number above your ship and the matching score at the top. The results show the winning ship, or all the leaders in a tie.

| Boost over the ice | Race to the line | Check the finishing order |
| --- | --- | --- |
| ![Four pilots race across the ice under a full moon](images/comet-crew.jpg) | ![The checkered finish in Sunset Canyon with one second left](images/comet-finish.jpg) | ![The winning ship and all four scores at the finish](images/comet-podium.jpg) |

### Flight radio

Open **Radio** from the title or pause screen. Choose **By world** to alternate between each world’s two songs or pick one song to loop across courses. Use the shoulder buttons or the `[` and `]` keys to skip. **Original synth** brings back the classic score.

![Flight Radio plays Wild Meridian and lists the new and original tracks for each world](images/comet-radio.jpg)

**Title music** controls the menu theme, *Airglow*. Use **Music** to change the volume or **Audio** to play just sound effects or silence everything. The game remembers these settings on this device. All tracks play offline.

The ship banks into a turn while the road twists, rises and dips ahead. With **System Settings → Accessibility → Display → Reduce motion** enabled, title and Hangar poses hold still, the camera stays level and lighting and scenery stay steady. The ghost flies level too. The game skips moving markers, overhead spans, the finish fly-through, speed streaks, screen shake, glint sweeps and drifting smoke. Targets, controls, collision points and countdowns stay the same.

[TeleOS Home](../README.md) · [Cartridge manifest](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/cartridge.xml) · [Flight log](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/site/flight-log.html) · [Artwork and sound](ART.md)
