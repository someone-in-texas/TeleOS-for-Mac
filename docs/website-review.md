# Optional website review

The official site is [teleos.games](https://teleos.games/). A contributor who also maintains website guides can ask a local agent to check them alongside TeleOS changes. The app, build and updater never read the site setting.

## Set up one checkout

After enabling [contributor mode](../AGENTS.md#enabling-contributor-mode), create the plain text file `Settings/Website.local.conf`. Put the absolute path of the website’s Git root on a single line. A leading `~/` also works. For example, a contributor with a separate site checkout could use the following.

```text
~/Projects/console-site
```

Use no quotes, environment variables or commands. Spaces in names are literal. Check that `git check-ignore Settings/Website.local.conf` reports the file and `git ls-files Settings/Website.local.conf` reports nothing. Keep this path out of commits, exports, public reports and other checkouts. Delete the local file to opt out.

## Check a console change

1. Skip this review when the setting is absent. Require a real `Settings/` directory and an ignored, untracked, regular file without links. Read it as plain text only. Resolve only a leading `~/` against the current home directory. Reject extra lines, parent traversal, symlinks, remote URLs and relative paths. Confirm the path is the top level of a separate local Git worktree outside the console and its personal folders. Report an unusable setting privately and continue the console task.
2. Follow the site’s own instructions. Inspect the worktree and existing changes without running site scripts. Compare the actual console diff to the site’s installation guide, shortcuts, navigation, agent instructions, game and controller specs, shop policies, release notes and version references. Check affected screenshots, captions, links, examples and tour hotspots. Keep historical films labeled with the build shown.
3. Tell the maintainer which pages or assets need work, or that no matching edits were found. A site edit requires a request for that work. Keep any authorized edits, tests, local checkpoints and review diffs separate from the console. Verify each Git root before staging. Publishing the console never publishes the site. Obtain a separate request before pushing or deploying it.
