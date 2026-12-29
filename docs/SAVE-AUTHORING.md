# Author a game with Universal Saves · spec 1

**Use Universal Saves by default whenever a game stores campaign progress, profiles, scores or unlocks.** Plan the format with the player before building the first durable feature. Decide what belongs to one playthrough, what must travel together and what belongs only to this device. Leave device settings, sound, controls, account data, cached media and credentials out. A game with no durable progress needs no declaration.

Work inside the selected game. Ship the same cartridge on both hosts. Never edit console files, profiles or another game's storage to enable this feature. Use synthetic data and a disposable test library. Provide a legacy browser route when needed.

## Choose one model

Add one optional child to the schema 1 `cartridge` element, alongside `runtime`. Place the validator below your runtime root. Include it in every distribution and shop preview. Keep the cartridge ID stable.

For a game with a single independent high score, use

```xml
<portableSaves api="1" model="independent" slots="1" schema="1" validator="validators/score-v1.json"/>
```

Save `validators/score-v1.json` with this content.

```json
{
  "type": "object",
  "properties": {
    "score": { "type": "integer", "minimum": 0, "maximum": 9007199254740991 }
  },
  "required": ["score"],
  "additionalProperties": false
}
```

An independent game can have 1–32 files. Keep a complete campaign in each one. A six-pilot game declares `slots="6"`. A file's position may change across machines. Never embed the local slot number in the portable identity.

For a linked scorebook, use exactly one logical slot. A book with twelve players still has only one TeleOS save.

```xml
<portableSaves api="1" model="shared" slots="1" schema="1" validator="validators/book-v1.json"/>
```

The following small book can carry a list of players and their shared unlocks.

```json
{
  "type": "object",
  "properties": {
    "players": {
      "type": "array", "maxItems": 12,
      "items": {
        "type": "object",
        "properties": {
          "id": { "type": "string", "minLength": 1, "maxLength": 24 },
          "name": { "type": "string", "minLength": 1, "maxLength": 48 },
          "score": { "type": "integer", "minimum": 0, "maximum": 9007199254740991 }
        },
        "required": ["id", "name", "score"],
        "additionalProperties": false
      }
    },
    "unlocks": { "type": "array", "maxItems": 256, "items": { "type": "string", "maxLength": 48 } }
  },
  "required": ["players", "unlocks"],
  "additionalProperties": false
}
```

Keep player IDs stable. Check uniqueness and every internal reference before loading or writing. Never merge part of a book with another. Load device preferences separately. For dynamic maps, serialize bounded, sorted name/value pairs. Avoid executable migrations or arbitrary input paths.

The v1 validator dialect requires a typed, closed object at the root and explicit types throughout. Each object declares `properties` and `additionalProperties: false`. Use `required` for mandatory keys. Bound every array with `items` and `maxItems`, and every string with `maxLength`. The dialect also supports `minItems`, `minLength`, numeric `minimum` and `maximum`, `enum`, `const` and a type paired with `null`. No references, extensions, regexes or network. Limit validators to 128 KiB, 32 levels and 4,096 schema nodes. Validate your own game rules as well.

## Files players can choose separately

Keep optional personal data separate when progress can work without it. In the Universal Saves edition of Lantern Isles, slots 1–3 are journeys. Slots 4–6 are calendars with dates and activity names. Export Selected can take either file or both. Back Up All Saves includes every eligible active calendar, including one with no journey. Explain the contents of plaintext backups before collecting this kind of data. Leave controls and device preferences local.

The host and game both enforce those slot types for Lantern Isles. An independent slot in a new game is interchangeable with every other slot by default. If a new title needs placement restrictions, arrange support and test import, duplication, restoration and recovery on both hosts before distributing it. For data that must always travel together, use a shared book like Soccer Breaker's linked club, or one self-contained file like Sustain's cassette.

## Integrate a single persistence layer

Feature-detect `window.TeleOS?.saves` in the main frame. Keep `TeleOS.version` at 1. The save API has its own version. When the capability is absent on an older host or in a browser, keep that game's existing storage behavior. An incompatible version or rejected request on a capable host must surface a useful error. Never silently fall back to another store or create a blank file after a failed read.

The following example opens an opted-in, one-file score game. Call it once, before enabling play. The returned `setScore` function takes the new value. Await it before claiming success. On a failure stop editing that file, display the error and reopen after review. An unsent or failed score remains visible to the caller. A checkpoint can only describe the same current file.

```js
async function openScores(saves) {
  if (saves.version !== 1 || saves.schema !== 1 ||
      saves.model !== 'independent' || saves.capacity !== 1) {
    throw new Error('A compatible save API is required')
  }
  const [file] = await saves.list()
  if (!['empty', 'ready'].includes(file.status)) throw new Error('Keep this file for recovery')
  const loaded = await saves.read(1)
  let token = loaded.token
  let score = loaded.entry === null ? 0 : loaded.entry.payload.score
  if (!Number.isSafeInteger(score) || score < 0) throw new Error('Unexpected score')
  let pending = null
  let queue = Promise.resolve()
  const request = payload => ({ slot: 1, token, label: 'High score', payload })
  saves.setCheckpointProvider(() => pending && request(pending))
  return {
    get score() { return score },
    setScore(value) {
      if (!Number.isSafeInteger(value) || value < 0) throw new Error('Invalid score')
      score = value
      const snapshot = { score }
      pending = snapshot
      queue = queue.then(async () => {
        const ack = await saves.write(request(snapshot))
        token = ack.token
        if (pending === snapshot) pending = null
      })
      return queue
    }
  }
}
```

* `list()` returns ordered `{slot,status,token,label,savedAt}` descriptors. Status is `empty`, `ready`, `damaged` or `unsupported`. Only empty accepts a new file. `read(slot)` returns `{token,entry}` with a detached entry or `null` for a confirmed empty file.
* `write({slot,token,label,payload})` resolves to `{token,saveId,savedAt}` after durable storage. The host owns identities, version ancestry and placement. A plain JSON object may use up to 8 MiB of canonical UTF-8, subject to the 16 MiB envelope and parser limits. Keep it smaller for responsive checkpoints. Use finite numbers and safe integers. Use `null` for intentional gaps. Avoid device paths and transient timestamps.
* `erase({slot,token})` is a distinct, user-initiated action with a native desktop confirmation. It returns the new empty descriptor. Respect cancellation. Never erase for a retry, reset on load or simulate a transfer by writing over another file. Leave import, export, activation and history to the console. The player can browse all information with a controller. Require a keyboard or mouse in a window for transfer or deletion.
* Register one synchronous checkpoint provider for the current document. Return a pending write or `null`. Do no I/O there. Call `setCheckpointProvider(null)` to unregister. Save frequently during play. Stop edits on suspension. Refresh descriptors and validate the active file again before resuming. Never rely on an asynchronous unload callback. Drain or invalidate pending callbacks before changing pilots.
* Handle `STALE`, `BUSY`, `INVALID`, `UNSUPPORTED`, `QUOTA`, `IO` and `CANCELLED`. Keep the last good state. Never automatically retry a stale token on a newly selected file. Show which action failed and how to retry safely. Treat an unavailable storage service differently from a confirmed absence of legacy keys.

## Upgrade and test

API 1, the `teleos.save` exchange format 2 and the cartridge payload schema are different versions. Hosts must keep supporting older adopted API generations indefinitely. A game never needs to adopt newer features just to keep working. Increment the positive payload schema only when the stored shape or meaning changes. Never reuse an old number. Arrange a reviewed, deterministic, validated migration before shipping an incompatible change. Preserve unreadable progress, old exports and reduced-capacity files.

An existing game needs a migration design before opting in. Inventory its own keys and backup formats, document each version, preserve the originals and prove a retry cannot duplicate or revive erased progress. Never scan other storage or assume an opt-in declaration migrates a legacy game. Coordinate required host adapters separately. Continue supporting existing custom backups until the player has a safe path.

For 3.0.2 and later, use the [cartridge migration guide](save-migration.md) to declare the ordered keys, limits and optional receipt for each slot. Implement the decoder in the game and test with the same cartridge on both hosts. A windowed review starts on Cancel, even for a clean initial copy.

For older packages with reviewed adapters, TeleOS 3.0.1 can copy progress automatically when the game has no existing Save Data and both checks agree on a fully readable set. The host shows a brief notice after the copy. Leave that notice and any review of damaged copies, unsupported formats, later edits or a replacement installation to the host. Keep the same save API and handle a failed check without writing over the originals.

Test the bundled and shop-installed forms, an old browser route, failed storage, a cold second launch, paused and rapid Home, Resume, close, full slots, transfer to another slot and back, replay, diverging copies, a damaged save and a newer unsupported schema. Test cancellation and every destructive warning. Include one immutable v1 example and its reload test in the project. Use the [player transfer guide](SAVE-DATA.md) for the round trip.
