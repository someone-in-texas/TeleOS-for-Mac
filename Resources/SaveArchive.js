'use strict'

// member(n) reads a host-staged snapshot. No source filenames or paths are
// taken from a save. Members are reverified one at a time on every use.
function saveArchive(host, codec, db) {
  const { check, open, bytes, index, backup, MiB } = codec
  function member(i, expected) {
    const text = host.member(i)
    const pkg = open(text)
    if (expected) check(expected.cartridgeId === pkg.cartridgeId && bytes(text) === expected.bytes &&
      expected.sha256 === host.sha(text),'STALE')
    return pkg
  }
  function inspect(indexText, count) {
    const single = indexText == null
    const header = single ? null : index(indexText)
    check(count === (header?.members.length || 1))
    const groups = new Map()
    for (let i = 0; i < count; i++) {
      const pkg = member(i, header?.members[i])
      if (!groups.has(pkg.cartridgeId)) groups.set(pkg.cartridgeId,{ id:pkg.cartridgeId,
        model:pkg.model, sources:[], count:0 })
      const group = groups.get(pkg.cartridgeId)
      check(group.model === pkg.model)
      group.sources.push({ i, checksum:pkg.sha256, expected:header?.members[i] || null })
      group.count += pkg.entries.length
    }
    return { groups:[...groups.values()], excluded:header?.excluded || [] }
  }
  function preview(c, group) {
    const locations = new Map()
    function *series() {
      for (const info of group.sources) {
        const pkg = member(info.i,info.expected)
        check(info.checksum === pkg.sha256,'STALE')
        for (const r of pkg.entries) if (!locations.has(r.revisionId)) locations.set(r.revisionId,info)
        yield pkg
      }
    }
    const review = db.preview(c,series())
    return { review, load(key) {
      const info = locations.get(key)
      const pkg = member(info.i,info.expected)
      check(info.checksum === pkg.sha256,'STALE')
      return pkg.entries.find(r => r.revisionId === key)
    } }
  }
  function emit(groups, excluded, forceSet) {
    const members = []
    let total = 0
    for (const { id, generation, selection } of groups) {
      db.exportRecords(id,generation,selection,text => {
        const item = { cartridgeId:id, bytes:bytes(text), sha256:host.sha(text) }
        total += item.bytes
        check(total <= 2048 * MiB && members.length < 512,'QUOTA')
        check(host.emit(members.length,text),'IO')
        members.push(item)
      })
    }
    check(members.length > 0)
    return { count:members.length, index:forceSet || members.length > 1 || excluded.length
      ? backup(members,excluded) : null }
  }
  return { inspect, preview, emit }
}
if (typeof module !== 'undefined') module.exports = saveArchive
