# GitHub installs and updates

TeleOS runs installed games from disk. A network connection is optional. For the first check, choose **Settings → Updates → Check Now**. A failed check leaves your installed files alone.

## What gets checked

| Installation | Source TeleOS follows |
| --- | --- |
| TeleOS built from a local Git clone | The origin and current branch recorded by the build. Comet Run and the bundled controllers come with it. |
| A game or controller in its own Git checkout | That project's origin and branch, even when the XML names an upstream project. |
| A shared game folder or controller XML | The optional `<repository>https://github.com/OWNER/REPO</repository>` in the manifest. TeleOS checks the default branch and looks for a newer published version. Unversioned copies use the manifest digest. |
| A mapping imported from GitHub | The repository and branch you reviewed, saved in local preferences alongside the mapping's digest. Only the XML is installed. |
| A portable console or a package with no GitHub source | Managed locally. A portable console can still check independent packages. |

GitHub checkouts use commit IDs. When the author leaves the version unchanged, a new commit can still be offered. A manually rebuilt app can be newer or older than its checkout. TeleOS records the commit it was built from and detects a new checkout source or branch. Rebuild manually after deliberately changing either. Keep the original checkout on disk.

## Reminders and privacy

**Automatic checks** and **GitHub CLI access** start off. Enabling automatic checks runs a check and allows another after a day when TeleOS is active on Home. Turning it off leaves manual checks available. **Stop Checking** cancels a check. TeleOS never installs in the background.

Checking requests repository metadata, the [branch reference](https://docs.github.com/en/rest/git/refs#get-a-reference) and the [manifest at that commit](https://docs.github.com/en/rest/repos/contents#get-repository-content) from GitHub. GitHub receives the requested repositories and references, the connection information and your account if you chose to authenticate. Checks do not upload local files, photos, controller data, play history or saves. TeleOS remembers available versions, reminder choices and installation receipts locally. A cached reminder cannot authorize an install.

* A **gold badge** beside TeleOS means an update is available. Open it or go to **Settings → Updates**. A **blue dot** on a game means the local game has changed since you played it.
* Choose **Hide This Version on Home** for one release. If the displayed version is unchanged, this hides that commit. Choose **Mute All Updates for This Item** to suppress its future reminders. Both choices are reversible and keep the item in Settings.
* **Local copy** means the current version is available on disk. A repository can be private, renamed, offline or inaccessible. No account is needed to keep playing. If you're invited, install [GitHub CLI](https://cli.github.com/), complete [`gh auth login --hostname github.com`](https://cli.github.com/manual/gh_auth_login) and enable **GitHub CLI access**. TeleOS requests the token as needed. Never enter it into a repository field. Disable the setting to stop using that login.
* Checking many repositories can reach [GitHub's request limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api). Check again later. Muting changes reminders, so use the automatic checks switch to control scheduled requests.

![A sample game shows separate controls for one version and all reminders](images/update-item.jpg)

## Install only from a source you trust

1. Close any suspended game and wait for pending screenshots. Use the keyboard or mouse in windowed mode. For new games choose **Add Game → From GitHub**. For mappings choose **Controllers → Import Controller → From GitHub**. A local folder or XML still works through **Choose Local**.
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
* **Personal content** — exports and backups still matter. Replacing the code does not roll back a game's saved data. Leave `MyCartridges/`, `MyControllers/`, `MyPhotos/`, the ignored contributor override and the WebKit store in place.
