# GitHub installs and updates

TeleOS runs installed games from disk. A network connection is optional. For a manual check, choose **Settings → Updates → Review updates → Check Now**. A failed check leaves your installed files alone.

## What gets checked

| Installation | Source TeleOS follows |
| --- | --- |
| TeleOS built from a local Git clone | The origin and branch recorded by the build. Bundled controllers come with it. Comet Run updates separately. |
| A game or controller in its own Git checkout | That project's origin and branch, even when the XML names an upstream project. |
| A shared game folder or controller XML | The optional `<repository>https://github.com/OWNER/REPO</repository>` in the manifest. TeleOS checks the default branch and looks for a newer published version. Unversioned copies use the manifest digest. |
| A mapping imported from GitHub | The repository and branch you reviewed, saved in local preferences alongside the mapping's digest. Only the XML is installed. |
| A portable console or a package with no GitHub source | Managed locally. A portable console can still check independent packages. |

These are the defaults when no policy is installed. Checkouts and GitHub XML imports can receive an offer for a new commit with an unchanged version. A manually rebuilt app can be newer or older than its checkout. TeleOS records the commit it was built from and detects a new checkout source or branch. Rebuild manually after deliberately changing either. Keep the original checkout on disk.

## Quiet TeleOS commits

Console maintainers can keep an individual commit out of update reminders. Add this exact Git trailer in a final paragraph separated from the subject or body by a blank line.

```text
Refresh the screenshots

TeleOS-Update: quiet
```

The marker works for any files, including documentation, scripts, pictures and videos. Without it, even a README edit can trigger a console update. Use the trailer once. A title, quoted example, duplicate marker or unrecognized value leaves the commit visible. When squashing or merging, choose the message that lands on the tracked branch. A merge has its own marker and TeleOS follows its first parent.

If every commit since the installed build is quiet, there is no new offer. An earlier regular update stays available under its original version or commit, so hiding it still works. The next regular commit uses the normal reminder rule. Review and installation always use the exact current branch tip, which includes the quiet changes. Native code still requires separate approval. This marker has no effect on independent games, controllers or catalogs.

When the tip differs from the installed build, TeleOS checks [commit messages and parents](https://docs.github.com/en/rest/commits/commits#list-commits) at GitHub revisions, up to four requests of 30 commits. If it cannot verify the history within those limits, it leaves the app in place and reports the problem in Updates.

## Updates from shops

A shop version controls its shelves. Each listed package has its own revision. The last verified subscription and visit history live under `MyShops/Subscriptions`. The private Mac cache holds verified GitHub snapshots and previews. Treat the subscription list, cache, local screenshots and private repository names as personal data. Keep them out of public archives and issue reports.

* **Game Gallery** — the [official catalog](https://github.com/someone-in-texas/TeleOS-Game-Gallery) in **Discover** follows reviewed pins for free games from the TeleOS team. TeleOS checks the Gallery’s GitHub identity and accepted history. A private or transferred package cannot use the public channel, even if a player has GitHub CLI access. Removing the Gallery pauses its pinned updates until the player adds it back.
* **Compatibility** — authors can declare a [minimum TeleOS version](../SHOP-SPEC.md#require-a-teleos-version). The console checks the offered revision on every install and update. Upgrade TeleOS first in Settings → Updates if prompted. The installed version stays available.
* A **pinned** copy follows the shop that installed it. The next reviewed commit must be a forward change on the same source and contain a higher numeric package version. Removing the shop pauses this channel. A change to a cover or the developer’s branch alone cannot trigger it.
* A **direct** GitHub copy keeps its original branch or release policy. Browsing a different shop or a fork never switches that choice. Use Settings → Updates to check the installed source independently.
* A **local folder** installs as a separate copy. Updates require separate review. A controller mapping imports only its XML. The original folder stays intact.
* A third-party developer may require an external step. Open the displayed HTTPS address only if you trust the operator. The developer controls access to the software on GitHub. TeleOS never processes payment or collects age or account details. Review the actual repository separately.

On Home, **Settings → Shops → Automatic shop checks** can revisit up to two stale catalog sources and the first four listings of a featured shelf per pass. With shop checks enabled, a new TeleOS version can check saved shops once before the daily interval expires. TeleOS tries when you reach Home or open the shop, even if the previous version checked recently. Starting the same version again or installing a different build of it leaves the normal schedule in place. Disabling automatic checks stops background GitHub work. Opening a shop or a detail page loads the requested information, and **⌘R** requests a fresh check. TeleOS loads repository screenshots and developer notes on demand. A shop can include its own screenshots and use a cover as a fallback or override. These choices affect the listing only. Private access always uses the existing GitHub CLI opt-in. A network error never grants permission to install from stale evidence.

### Review a source change

A publisher may [move a game](../SHOP-SPEC.md#move-a-listed-game) to another GitHub repository or folder. Refresh the original shop in Discover. The version beside the refresh status identifies your saved catalog. On the first shelf, press **Up** for shop options, **Left** or **Right** to choose a button and **A** to use it. **Down** or **B** returns to your game. **X** toggles its wishlist heart. **Y** refreshes the catalog or cancels a check in progress. If you still have Game Gallery 1.2.0, install TeleOS 3.0.3 and refresh to Gallery 1.2.8 or later. Keep your existing subscription. TeleOS can reopen an earlier Gallery from its exact verified revision or restore a missing snapshot online.

If an earlier reader already saved the destination, the new reader can restore the missing declaration from that same verified revision. Each listing must match the saved source, ID, kind and pin.

1. Open the game marked **Source Change Pending**. You can also choose **Manage Shops → Sources**. The rest of the catalog stays available. Background checks never open the review for you.
2. Close any suspended game. Reconnect and choose **Review New Source**. Compare the old and new paths, verified owners, game versions, internet access and the shop’s explanation. Choose **Cancel** to keep browsing. The decision waits through restarts and offline play.
3. For a trusted shop with the same verified owner throughout the move, use **X** for details, **B** to cancel or **Right**, then **A** to accept on the same controller. For an untrusted shop, a change of owner or a separate developer access step, use a keyboard or mouse in a normal window. Open the repository and commit links if useful. Check the acknowledgement before choosing **Accept New Source**. A previous approval of a single version cannot approve this change.
4. The shop now points at the new location. Your installation, its receipt and its update source stay as they were. For an intact, pinned copy installed by this shop, choose **Change Update Source** when a newer game is available. **Update & Switch** installs that version and moves future updates. A separate installation, fork or edited game stays independent.

If verification fails, reconnect and refresh the original shop. Keep the installed game, subscription, receipts and backups. Ask the publisher to check a missing declaration or historical revision. A changed proposal, permission or game requires a fresh review. If TeleOS was interrupted during a switch, reopen the same library. The saved receipt tells TeleOS which verified copy to keep. If either tree has changed, keep both copies for manual recovery.

The game ID and play history stay in place. Game authors decide which saves can be read or migrated. Check [Save Data](SAVE-DATA.md) before changing versions. You can keep the old game and its progress while you decide.

### Keep each installation separate

TeleOS keeps GitHub installation records, curated pins, reminders and recovery paths per library. The first library opened after a 1.9.1 upgrade receives a copy of the previous shared records because that release did not record a library path. The original records remain intact. A second checkout or portable library starts independently. Check the source shown in Settings if you use several installations or change a library’s location. A damaged registry or missing expected pin pauses installation for review.

Keep the original library and its settings together. A new pinned installation leaves an empty marker in `.git/teleos-shop-pin` for a checkout or a directory extended attribute for an exported game or controller. An export needs a volume that supports extended attributes. The marker stops a copy with a missing receipt from switching to direct updates. It carries no permissions. Older copies and transfers that strip this metadata lack that safeguard. If a receipt is missing, use the original library and restore its records from backup before updating. Check the source with the shop publisher if recovery is unavailable.

Once you save a catalog with source moves, use TeleOS 3.0.3 or later for that library. Older versions cannot read the new subscription list safely. If you launch an older app by mistake, reopen the updated app to manage shops. Leave the saved list in place.

The [wishlist](../SHOP-SPEC.md#wishlist), saved shop selection, theme mute, shop trust and controller permissions are local to that library. Removing a shop revokes its trust and controller permissions. A bookmarked listing can outlive its catalog. Neither choice changes the GitHub update channel of an installed package.

### Review an installation

A cached catalog can open offline. To install from a shop or take its pinned update, the console checks the current shop and package again before transfer and activation. A removed listing, a changed access rule, an unavailable GitHub revision or altered staging files stop the installation. Refresh the original shop and check the source. A local folder listing makes an independent copy.

The included **TeleOS Game Gallery is trusted by default**. In [trusted shops](../README.md#install-with-a-controller), confirm **Install** or **Update** on a game with the same controller, including in full screen. Trust skips the per-download GitHub checkbox. The offer must match the listing and the installed copy’s channel. **About** shows the source. Games run code and may use HTTPS.

Choose trust separately for each new shop. The box starts clear and choosing it opens a risk warning. **Settings → Manage Shops → Untrust** restores source review even offline. Separate per-version approvals still apply to individually approved new installs. Use a keyboard or mouse in a normal window for permission changes, developer access steps and updates through **Settings → Updates**. [Shop permissions](../SHOP-SPEC.md#controller-installation) explains the checks.

## Package update policies

Open an item in **Settings → Updates** to see its source, installed version and alert rule. Independent authors can set `updatePolicy` in the [cartridge](../CARTRIDGE-SPEC.md#choose-when-players-hear-about-an-update) or [controller](../CONTROLLER-SPEC.md#update-policy) manifest. This leaves the native TeleOS updater and bundled software on their existing path.

| Installed value | When an offer appears | What Hide This Version remembers |
| --- | --- | --- |
| Omitted | Existing behavior in the table above. Without versions a shared copy uses its manifest digest. | A different displayed version, otherwise the exact commit |
| `commit` | A different eligible commit, including a documentation edit | The exact commit |
| `version` | A strictly higher manifest version on the selected branch | The normalized version, including any prerelease |
| `release` | A strictly higher stable GitHub release on the selected branch | The normalized release version |

A folder or XML file sent without Git has no commit history. Under `commit`, a different manifest gives an immediate offer. If the manifest matches, TeleOS remembers that first observed commit locally and can flag subsequent changes to any file. This observation never authorizes an installation.

**Recommended for authors** — use `version` to keep ordinary development quiet. Keep `1.4.0` through a README change, a log edit and an unfinished asset. Publish `1.4.1` with the next playable build. No special commit messages are required. A version alert controls reminders. The branch may still include unfinished changes when players install or review it. Choose `release` or distribute a pinned snapshot if the exact build matters.

**Ordering** — use one to three decimal components, no leading zeroes, and optional SemVer `-prerelease` and `+build` identifiers. `1` = `1.0` = `1.0.0` and `1.9` < `1.10`. A prerelease sorts below its stable version. Compare dot-separated identifiers in order. Numbers compare numerically and precede text. Text uses ASCII order. A shorter matching prefix comes first, so `1-rc` < `1-rc.2` < `1-rc.10` < `1`. Build metadata never changes precedence. Use up to 32 ASCII characters for games and 24 for controllers. A missing or invalid required version stops the check with an explanation. Omitted policies keep legacy display labels and the original natural-number comparison for shared copies.

**Migration** — TeleOS checks the installed policy. Adding `commit` upstream cannot bypass an installed `version` policy. To change channels, deliver the declaration through the existing channel, with a version bump for version checks and a new stable release for release checks. The review sheet shows the proposed change. Accepting and installing the update adopts it. You can also replace your own local copy deliberately and refresh. Keep IDs stable. An existing clone always follows its own origin and branch, including a fork. An imported XML mapping continues to follow its receipt. When a previously shared copy becomes a GitHub install, omitted policy follows commits.

**Publishing releases** — put `release` in both the branch and the tagged manifest for new installs. Publish a GitHub release using a stable number such as `1.4.1` or `v1.4.1`. Its manifest must match the package ID and tag version. Shorter forms can be equivalent, but any `+build` suffix must match exactly. Drafts, prereleases and tags without a published release are skipped. If the selected branch has no suitable release, TeleOS explains why and keeps the local copy. It never substitutes a development tip.

Checks read up to 120 entries from the [release list](https://docs.github.com/en/rest/releases/releases#list-releases) and try the six highest stable candidates. TeleOS resolves the [tag reference](https://docs.github.com/en/rest/git/refs#get-a-reference), follows at most four [annotated tag objects](https://docs.github.com/en/rest/git/tags#get-a-tag) and checks [branch ancestry](https://docs.github.com/en/rest/commits/commits#compare-two-commits). It reads the root manifest at the resolved commit. A damaged tag or mismatched manifest needs attention from the author. TeleOS checks the selected release again before and after download, stores an accepted tag and commit in the receipt and detects a moved tag on subsequent checks. Publish fixes under a new version. Never retarget a published version.

## Catalog changes

The [shop format](../SHOP-SPEC.md#refresh-and-arrivals) uses the same version rules for a separate catalog. The default for a shop is `version`. Its collection revision tracks distinct listing sources. A shelf reorder creates no arrivals. A new listing creates no gold software badge or blue unread dot. The offline validator checks local files and reports unresolved GitHub entries without querying the network.

## Reminders and privacy

Open **Settings → Updates → Review updates** to choose which sources TeleOS checks daily on Home. Checks never install software.

- **TeleOS checks** are on by default. The default check uses the official TeleOS for Mac repository on `main` without signing in. A portable app or a separately linked library does not supply a console checkout. A fork or another branch needs an explicit choice before a scheduled request. The existing Mac branch and commit rules still apply.
- **Game and controller checks** are off by default. On first launch or an upgrade without a previous choice, **Yes** enables daily checks for eligible packages. **Not now**, Back or closing the prompt waits for a newer TeleOS version. **No** explains how to enable checks and stops future invitations.
- **Check Now** checks the eligible console, games and controllers once, even when scheduled checks are off. Open a single item to check only that source. **Stop Checking** cancels a check.
- **GitHub CLI access** and **Settings → Shops → Automatic shop checks** are independent and start off. The invitation changes neither. A TeleOS upgrade can bring forward a shop check only when shop checks are enabled.

An explicit choice made with the old combined switch carries over to each check it controlled. Each new switch can be changed independently. A missing old preference uses the defaults above. Opting out or back in through Settings counts as a decision. Your console and package schedules have separate daily timers. Launching with `TELEOS_OFFLINE=1` skips scheduled console and package checks for that session.

Checking requests repository metadata, the [branch reference](https://docs.github.com/en/rest/git/refs#get-a-reference) and the [manifest at that commit](https://docs.github.com/en/rest/repos/contents#get-repository-content) from GitHub. GitHub receives the requested repositories and references, the connection information and your account if you chose to authenticate. Checks do not upload local files, photos, controller data, play history or saves. TeleOS remembers available versions, reminder choices and installation receipts locally. A cached reminder cannot authorize an install.

* A **gold badge** beside TeleOS means an installed item has an available update. Open it or go to **Settings → Updates**. A **blue dot** on a game means the local game has changed since you played it. New listings in a shop are separate. Refreshing a catalog cannot light the software badge.
* Choose **Hide This Version on Home** for one offer, following the table above. Choose **Mute All Updates for This Item** to suppress its future reminders. Both choices are reversible and keep the item in Settings.
* **Local copy** means the current version is available on disk. A repository can be private, renamed, offline or inaccessible. No account is needed to keep playing. If you're invited, install [GitHub CLI](https://cli.github.com/), complete [`gh auth login --hostname github.com`](https://cli.github.com/manual/gh_auth_login) and enable **GitHub CLI access**. TeleOS requests the token as needed. Never enter it into a repository field. Disable the setting to stop using that login.
* Checking many repositories can reach [GitHub's request limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api). Check again later. Muting changes reminders, so use the corresponding switch to control scheduled requests.

![A sample game shows separate controls for one version and all reminders](images/update-item.jpg)

## Install only from a source you trust

1. Close any suspended game and wait for pending screenshots. Use the keyboard or mouse in windowed mode. For direct game imports choose **Add Game → Add Manually… → From GitHub**. For mappings choose **Controllers → Import Controller → From GitHub**. A local folder or XML still works through **Choose Local**.
2. For new installs enter `https://github.com/OWNER/REPO`. Existing clones may use the normal GitHub SSH forms. TeleOS reconstructs GitHub HTTPS addresses, disables redirects, ignores global [Git rewrites](https://git-scm.com/docs/git-config#Documentation/git-config.txt-urlltbasegtinsteadOf) and declines custom transport settings. No other hosts, tokens in URLs, branch links, archives, submodules or symbolic links are accepted for in-app installs.
3. For an update choose the package and **Review & Install**. Review the full URL, owner, branch, commit, ID, version and access. Check the box yourself. An exact URL and commit identify a source. They cannot guarantee it is trustworthy. Cancel if the owner or changes are unfamiliar. The same review is required next time.
4. TeleOS checks the reviewed GitHub IDs, commit and manifest again. It stages and validates files before activation. A clean Git checkout advances only by fast-forward. Keep local changes, unusual Git settings and divergent histories for manual review.
5. **TeleOS only** asks again before **Build & Restart**. This step runs the selected native build scripts with your Mac account's permissions. The console builds a separate app, verifies its local signature, restores the link to your personal folders, keeps a recovery copy and relaunches. The old process waits for the replacement to finish launching. Signing here checks integrity. It does not certify the source or its author. Use the manual workflow for a custom signing identity.

Games execute the author's HTML and JavaScript on launch. Review any HTTPS access and keep a backup of important saves. Use a root `cartridge.xml` and include the playable files at the referenced paths. TeleOS never runs a game’s package scripts. A source-only repository may need a separate trusted build in a personal project or a playable ZIP from its author.

A controller import requires `Controller.xml` at the root. TeleOS applies only the validated mapping. A separate full Git checkout you maintain under `MyControllers/` can update its tracked files. No companion driver or package code is loaded. See the [cartridge spec](../CARTRIDGE-SPEC.md) and [controller spec](../CONTROLLER-SPEC.md).

## Recovery

* **Shared folder** — an update to a direct subfolder of `MyCartridges/` keeps the original in a hidden `.Game-Recovery-*` folder. An external folder stays in place and the updated copy goes into `MyCartridges/`. A replaced XML mapping has a hidden `.Mapping-Recovery-*` backup. Use **Show Previous Copy in Finder** when available. Keep only one active copy of each ID.
* **Git checkout** — inspect `git show refs/teleos/previous` in that project before deciding how to recover. This points to the previous fast-forward's starting commit. Preserve uncommitted work. A checkout can move forward even if an app launch fails. Never reset a branch to resolve an update notification.
* **Native app** — a failed build leaves the current app alone. A completed exchange keeps the previous signed app in a hidden `.TeleOS-Recovery-*` directory beside the app. If macOS cannot start the replacement, TeleOS attempts to exchange the two back. Quit before restoring any app manually. To rebuild from the verified checkout, run `make install` there again.
* **Personal content** — exports and backups still matter. Replacing the code does not roll back a game's saved data. Leave `MyCartridges/`, `MyControllers/`, `MyPhotos/`, `MyShops/`, the ignored contributor override and the WebKit store in place.
