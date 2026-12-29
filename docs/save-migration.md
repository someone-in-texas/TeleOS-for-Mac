# Bring older progress into Universal Saves

Use this optional TeleOS 3.0.2 extension when a game already stores progress in its own web origin. A new game can start directly with Universal Saves. A game already using the service can add a migration without changing its ID, slot model, validator or payload schema.

## Declare the sources

Keep the existing `portableSaves` in `cartridge.xml`. The example has one file whose validator requires a nonnegative integer score.

```xml
<portableSaves api="1" model="independent" slots="1" schema="1" validator="validators/score-v1.json"/>
```

Ship a plain UTF-8 file named **`teleos-save-migration.json`** directly inside the runtime root. For `<runtime type="web" root="site"/>`, that means `site/teleos-save-migration.json`. Include it in builds, ZIPs and shop packages. This keeps the manifest readable by earlier shop and game readers. Only 3.0.2 and later recognize the file. Check the packaged game before publishing. A missing file leaves the game on its previous save path.

```json
{
  "version": 1,
  "slots": [
    {
      "slot": 1,
      "keys": ["game.score", "game.score.bak"],
      "labels": ["Score", "Last good copy"],
      "maxBytes": 4096,
      "versions": {"version": 1}
    }
  ]
}
```

- Use one to 32 distinct one-based destinations within the declared capacity. A shared book uses slot 1. Omit slots with no older data.
- List one to four literal local storage keys per slot, primary first. Use each key once, including receipt keys. Use 1–128 ASCII letters, digits, dots, underscores, colons or hyphens. No URLs, paths, wildcards or storage enumeration. Optional `labels` give each copy a short source name of up to 32 characters.
- Set `maxBytes` per copy in UTF-8 from 1 byte through 8 MiB. Use the smallest ceiling that accommodates all valid old files, including multibyte text. The whole declaration is limited to 32 KiB. The private exchange also has a 64 MiB limit including JSON escaping.
- Give `versions` one to four field names and nonnegative integer ceilings through 2147483647. Use identifiers of up to 32 ASCII letters, digits and underscores, starting with a letter or underscore. If a field is absent, the game must decide whether this is a recognized early format. If any copy exceeds a ceiling, the whole slot is protected. An optional `wrapped` field names a property containing a JSON string. The same limits apply to that inner object.
- For a game that needs this feature to open safely, set `minimumTeleOSVersion` to `3.0.2`. Test updates on older compatible hosts separately. A host with API 1 can predate this extension. Keep the original storage and recovery path.

## Propose a copy in the game document

Register synchronously before the first save operation. The game reads detached strings. TeleOS reads only the declared keys in the live main document's own origin. It parses bounded JSON objects and sends frozen arrays of copies and states. Missing or damaged copies are null. A fully empty set needs no decoder. A set with no readable copy or an unsupported version stays protected without calling the game.

```js
async function openScores(saves) {
  function decode({detail}) {
    const {copies, propose} = detail
    for (const [index, text] of copies.entries()) {
      if (text === null) continue
      const old = JSON.parse(text)
      if (old.version !== 1) return propose({status: 'unsupported'})
      if (!Number.isSafeInteger(old.score) || old.score < 0) continue
      return propose({index, label: 'High score', payload: {score: old.score}})
    }
    propose({status: 'damaged'})
  }
  window.addEventListener('teleos:saves-legacy-v1', decode)
  try {
    return await saves.list()
  } finally {
    window.removeEventListener('teleos:saves-legacy-v1', decode)
  }
}
```

Use `detail.slot` and `detail.states` to distinguish slots, absent keys and damaged companions. Choose a readable zero-based index, a display label of 1–64 characters and a complete payload. For two alternating revisions, choose the newest valid revision. For linked data, validate the whole book. Reject broken references and unknown formats. Keep device preferences local. Propose exactly once per event, synchronously and deterministically. Avoid writes, downloads and side effects. TeleOS snapshots the result immediately and checks the installed validator. The game cannot select another slot or grant confirmation.

## Check existing receipts

A slot can name one optional `receipt` key alongside `keys`. TeleOS passes its original string, up to 4096 UTF-8 bytes, as `detail.receipt`, or null if absent. A game with its own markers must verify the marker against the specific slot and copies. Report `{status: 'adopted'}` for an already completed transfer or `{status: 'deleted'}` for an intentional deletion. A marker cannot delete or replace a current save. If an adoption is reported without a catalog, the file stays protected. For a pending or interrupted transfer, validate and propose the complete payload again. Never treat an unrecognized receipt as proof of completion.

## Review and recover

Use a keyboard or mouse in a window to review the source, destination and conflicts. **Cancel** comes first. For a long list, **Next** shows another page. Only the final **Continue** approves the transfer. Only an explicit initial cancellation returning `LEGACY` allows the game to keep using its old store. Show other errors, including `DESKTOP`, `CANCELLED`, `STALE`, `UNSUPPORTED`, `IO` and `QUOTA`. Never substitute empty progress for a failed open.

The service repeats the inventory and checks the reviewed installation, catalog, every copy, marker and proposal before committing. It preserves originals and records adoption receipts in the same transaction as the saves. Existing active saves stay in play. Readable changes to originals can become pinned versions in Save History. Accepted originals stay acknowledged after deletion, loss of a reply or a switch back to a previous installation. No other game can claim those receipts.

Test with fictional data. Try Cancel, a damaged primary with a good backup, a future backup, a change while the review is open, an interrupted transfer, a cold reopen and deletion. Verify that an older game using the original keys still has those bytes, and that reopening the managed game never silently restores deleted progress.
