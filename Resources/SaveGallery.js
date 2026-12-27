'use strict'

// Photo bytes stay in the native gallery. This separate, closed index never
// grants access to a path or to the game catalog.
function saveGallery(codec, command) {
  const { check, keys, parse, uuid, signed, hash, digest, integer, MiB } = codec
  const { action, text, members } = command
  const header = { format:'teleos.gallery', version:1 }
  const raw = action === 'pack' ? signed({ ...header, members }, MiB) : text
  const index = parse(raw, MiB)
  keys(index, 'format version members sha256')
  check(index.format === header.format && index.version === header.version,'UNSUPPORTED')
  check(Array.isArray(index.members) && integer(index.members.length,1,4096))
  check(index.sha256 === hash({ ...header, members:index.members }))
  const ids = new Set()
  let total = 0
  for (const member of index.members) {
    keys(member,'id bytes sha256')
    check(uuid(member.id) && !ids.has(member.id) && integer(member.bytes,1,220000000) && digest(member.sha256))
    ids.add(member.id)
    total += member.bytes
  }
  check(total <= 16 * 1024 * MiB,'QUOTA')
  if (action === 'pack') return raw
  if (action === 'open') return index
  check(action === 'plan' && Array.isArray(members) && members.length === index.members.length)
  const local = new Map(command.local.map(m => [m.id,m]))
  const include = []
  let conflicts = 0, duplicates = 0, bytes = 0
  for (const [i,item] of index.members.entries()) {
    check(hash(item) === hash(members[i]))
    const prior = local.get(item.id)
    if (!prior) { include.push(i); bytes += item.bytes }
    else if (prior.sha256 === item.sha256) duplicates++
    else conflicts++
  }
  return { include, conflicts, duplicates, bytes, digest:hash([index.sha256,command.local]) }
}
if (typeof module !== 'undefined') module.exports = saveGallery
