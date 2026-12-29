# Move saves and screenshots

Open **Settings → Save Data**. Choose **All Saves** to browse by title, last played or size. For one game, open **Game Details → Save Data** from Home or All Games. Back returns to that game's details or to the Settings row you started from.

Use a controller to browse the lists, enter details, scroll and go back. To pick a file, export, import from disk, pin, restore, switch books or delete anything, use a **keyboard or mouse in a normal window**. Leave full screen first. Review the game, file, proposed change and any expiring versions. Cancel is selected first. A held button cannot approve a change.

**Coming back to an older game?** Open it in a window to [review older progress](#older-games-and-rollback). Leave your original files in place.

## What is taking up space?

* **Storage Management** shows available space on the save volume, active data, history, pinned data and the size of each installed, bundled or linked game. The game size covers its local files, excluding repository metadata and Finder layout files. It can include files outside the runtime inside the game folder. Open a game to see its version and when it was last played beside the readable size. An unavailable measurement is not zero.
* A file's **Storage** row separates game data from the complete save with metadata. A date helps identify a copy. It never decides which progress wins. History contains inactive versions. Pinned data is already included in history. These are logical sizes. Shared payloads, filesystem allocation, database overhead and temporary staging can change actual disk use.
* **Gallery** shows the total space for readable screenshots and one row per game. Sort by size, screenshot count or title. TeleOS screens have their own group. Open a group for dated thumbnails and file sizes, newest first, 12 per page. Select one for the exact size. Home → Gallery has full-size pictures and filters. Check the count of skipped unreadable or duplicate files before relying on an export.
* **This game manages its own saves** means the game still uses its own storage. Its private progress is outside these totals and backups. Use that game's own transfer instructions. Play time, accounts, credentials, device choices and settings are separate.

## Move a save to another console

1. Save in the game. Close it on both systems. Returning Home can leave it suspended. Resume and save first if needed. TeleOS will not automatically close a game for a transfer.
2. On the source, open a file and choose **Export save**, or use **Export Selected** for several. Review the list, then choose a writable destination. For a full library, use **Back Up All Saves**. Read the exclusions. This backs up eligible active files. Export important history versions and your gallery separately.
3. Keep the original. Copy the entire `.teleos-save` file or `.teleos-backup` directory to the other console. Leave numbered members and `index.json` together. Wait for writes to finish before disconnecting a drive. These are **unencrypted** copies. Share them only with someone you trust.
4. Install the same trusted game on the destination. Open it once to check existing progress, then close it. Use **Import Saves**. Choose the save file or the `index.json` inside a backup. Review each game independently. An invalid or incomplete set must be copied again from the original.
5. Compare the incoming and current summaries. **Add save** uses an empty file. **Update existing save** returns the same pilot to its local file even if every slot is full. The outgoing version stays in **Save History**. If two consoles played separately, keep both versions, use a free file for a separate playable copy when offered, or leave the current one untouched. A shared scorebook travels as a unit. Switching affects **all players**.
6. Confirm only the intended destinations. Check the results, then load the file in the game. Keep the original until you verify progress. On an interrupted multi-game import, reopen the original set. Accepted versions are recognized on replay. Future play on either machine stays local.

For example, Ivy can leave File 02, play in File 05 elsewhere and return to File 02. Two different pilots called Ivy are separate saves. For a shared game, player names and records stay in one book. You cannot merge two friends' scorebooks by importing both.

## What travels with each game?

These entries describe the Universal Saves editions. If an older copy still manages its own files, use its in-game backup instructions.

| Game | Files you can take | What stays on this device |
| --- | --- | --- |
| Comet Run | Any of six pilots, including the Hangar, ghosts and a flight in progress | Quick Race data and the last pilot selected |
| Splitstone | Any of six campaigns with the party, route, room, XP and Puzzle Club cards | Arcade scores and wardrobe presets |
| Soccer Breaker: Rebound | One scorebook for the whole club, including 12 seats, paused runs, records, patches, the Ball Rack and Arcade cards | Input bindings, volume and accessibility preferences |
| Lantern Isles | A journey and a separate mindfulness calendar for each of Willow, Alder and Birch | Sound, display, control and mindfulness preferences |
| Sustain | One cassette with your current walk and first finished recording, including the timing of the music | Rumble, volume and other device choices |

**Taking a Lantern Isles journey without its calendar** is as simple as choosing **Export Selected** and selecting only the journey. You can also take a calendar by itself. A calendar goes into a calendar position, even when its matching journey is empty. The two files have separate histories. **Back Up All Saves includes every eligible calendar.** A calendar contains local dates and activity names, such as Breathing or Scroll to Sleep. Anyone with the backup can read them.

## Recover or free space

Open **Save History** to inspect inactive versions. Pin an important snapshot before taking a risk. The newest ten unpinned versions per identity are retained in addition to pins. Ordinary gameplay saves update current progress. They do not create a timeline of every autosave. Restore a version, export it without playing it or restore a separate copy into an empty independent file when offered.

**Delete save** removes the active file from play and keeps a recovery version in history. The old identity is retired. A recovered independent file gets a fresh identity. Deleting a history version or screenshot is permanent. Export a verified copy first. Unpinning can make a version eligible for cleanup. Removing a game leaves managed progress under **Saves for Uninstalled Games**. Export from there or reinstall a trusted compatible copy to play.

If space runs out, cancel and leave the source intact. Free room for the new files, recovery version and temporary staging, or export to another writable disk. Use a fresh destination if the medium rejects safe publication. If a checkpoint failed, review the last successful save before acknowledging the warning. If anything changed during review, reopen the page and compare again. After an interrupted confirmation check the current file and history before retrying. Never delete the catalog or edit a checksum to get past an error.

## Copy your Gallery

Choose **Gallery → Export gallery** for all readable pictures or select a game and choose **Export screenshots** for that group across all pages. If the collection exceeds 4,096 images or 16 GiB, export groups separately. An oversized group offers **Export this page**. Keep each export in its own folder. Screenshots and descriptions may show names, messages or other personal information.

Copy the entire `.teleos-gallery` directory. At the destination choose **Import gallery** and select its `index.json`. Compare the count and size. Only new pictures are added. A duplicate is skipped. A conflicting picture with the same ID leaves the existing one intact. Review the result before removing anything. Retry the original folder after a partial import.

To remove one screenshot, open it first. **Delete all screenshots in group** covers every page in that group, including filtered copies. Review the name, count and size, and verify a backup before confirming. A renamed game keeps its group. Different games with the same name have separate IDs. Removing screenshots is permanent and leaves saved games alone.

## Older games and rollback

In TeleOS 3.0.2, games can declare the files to check. Use a keyboard or mouse in a normal window. Check the original source, file number and any conflicts. **Cancel** is selected first. On a first transfer, Cancel usually keeps the old files active. **Continue** copies readable progress, reserves damaged or newer files and leaves the originals in place. If a transfer is interrupted, reopen the same game. Previously accepted files stay accounted for, even after you remove a managed save.

Older cartridges can still use the automatic import introduced in 3.0.1. When you open a [supported game](#what-travels-with-each-game) with no existing Save Data in this profile, TeleOS checks that game's old files twice. If both checks find the same readable progress and no damaged or unsupported files, TeleOS copies your progress automatically. For one pilot, you'll see **1 save imported** with a checkmark. You can keep playing with your controller.

The originals stay in place and new progress goes to Save Data. There's no notice if there's nothing to copy or you reopen the game with the same files. In Lantern Isles, eligible calendars become separate saves and **Back Up All Saves** includes their dates and activities.

If a file or backup looks damaged or uses an unsupported format, open the game in a normal window. Use a keyboard or mouse to review the affected files. **Cancel** is selected first and keeps the original files active on this first transfer. **Continue** copies what TeleOS can read and reserves any slots it can't recover.

If an older game later changes the originals, **Continue** keeps readable changes as pinned copies in **Save History**. Your current saves stay active. If TeleOS asks you to review a replacement installation, continue only if you trust it to read your saves.

Before returning to an older build, close games and keep verified exports plus the current installation and profile. Old builds may show only their pre-migration progress. They cannot read subsequent managed changes. Avoid playing two branches unintentionally. To recover, reopen a compatible build with the original profile, review its current saves and history, then import a verified copy if needed. A newer game schema can require a compatible game version. Never discard an unreadable original.
