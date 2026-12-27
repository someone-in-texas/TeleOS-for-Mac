'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const C = require('../../Cartridges/CometRun/site/circuit.js')
const pilotLibrary = require('../../Cartridges/CometRun/site/persistence.js')

function mock() {
  const memory = new Map()
  const legacy = { getItem: k => memory.get(k) ?? null, setItem: (k,v) => memory.set(k,v), removeItem: k => memory.delete(k) }
  let token = 0
  const rows = Array.from({length:6}, (_,i) => ({slot:i+1,status:'empty',token:String(++token)}))
  const entries = Array(6).fill(null)
  const api = { version:1, model:'independent', capacity:6, schema:1,
    list: async () => structuredClone(rows),
    read: async slot => ({token:rows[slot-1].token,entry:structuredClone(entries[slot-1])}),
    write: async request => {
      const i = request.slot-1
      assert.equal(request.token,rows[i].token)
      const saveId = 'pilot'+i
      entries[i] = {schema:1,saveId,payload:structuredClone(request.payload)}
      rows[i].token = String(++token)
      rows[i].status = 'ready'
      return { token:rows[i].token,saveId }
    },
    erase: async request => {
      const i=request.slot-1
      assert.equal(request.token,rows[i].token)
      entries[i]=null
      return rows[i]={slot:i+1,status:'empty',token:String(++token)}
    },
    setCheckpointProvider(fn){api.checkpoint=fn} }
  return {memory,legacy,api,rows,entries}
}
test('browser, legacy host and explicit adoption cancellation keep the old path',async()=>{
  const {memory,legacy,api}=mock()
  memory.set('record','400')
  for(const bridge of [undefined,{...api,list:async()=>{throw {code:'LEGACY'}}}]) {
    const files=pilotLibrary(C,bridge,legacy)
    await files.load()
    await files.write(4,C.pilot('Ivy'))
    const reopened=pilotLibrary(C,bridge,legacy)
    await reopened.load()
    assert.equal(reopened.files[4].name,'Ivy')
    await reopened.erase(4)
    assert(!memory.has(C.slotKey(4)))
    assert.equal(memory.get('record'),'400')
  }
})
test('missing storage, a protected slot or failed managed launch cannot initialize empty pilots',async()=>{
  const {api,legacy,rows,memory}=mock()
  memory.set(C.slotKey(0),'unchanged')
  const broken=pilotLibrary(C,undefined,{getItem(){throw Error()}})
  await assert.rejects(broken.load())
  assert.equal(broken.available,false)
  const offline=pilotLibrary(C,{...api,list:async()=>{throw {code:'IO'}}},legacy)
  await assert.rejects(offline.load())
  await assert.rejects(offline.write(0,C.pilot('Bee')))
  rows[0].status='damaged'
  const lib=pilotLibrary(C,api,legacy)
  await lib.load()
  assert(lib.files[0].damaged)
  await assert.rejects(lib.write(0,C.pilot('Bee')))
  assert.equal(memory.get(C.slotKey(0)),'unchanged')
})
test('serial snapshots, refreshed final checkpoint, second launch, erase and no dual writes',async()=>{
  const {api,legacy,entries,memory}=mock()
  const live=C.pilot('Ivy')
  const lib=pilotLibrary(C,api,legacy)
  await lib.load(()=>({i:1,pilot:live}))
  const writes=[]
  for(let i=0;i<6;i++) writes.push(lib.write(i,C.pilot('File '+i)))
  await Promise.all(writes)
  writes.push(lib.write(1,live))
  live.credits=100
  writes.push(lib.write(1,live))
  live.credits=110
  await Promise.all(writes)
  assert.equal(entries[1].payload.credits,100)
  await api.write(api.checkpoint())
  await lib.resume()
  live.credits++
  await lib.write(1,live)
  const second=pilotLibrary(C,api,legacy)
  await second.load()
  assert.equal(second.files[1].credits,111)
  assert.equal(second.files[5].name,'File 5')
  await second.erase(1)
  assert.equal(entries[1],null)
  assert.equal(memory.size,0)
  assert.equal(entries[2].payload.name,'File 2')
})
test('rapid Home, Resume and Home reuses the committed snapshot while tokens refresh',async()=>{
  const {api,legacy,entries}=mock()
  const live=C.pilot('Ivy')
  const lib=pilotLibrary(C,api,legacy)
  await lib.load(()=>({i:1,pilot:live}))
  await lib.write(1,live)
  live.credits=5
  await api.write(api.checkpoint())
  const refreshing=lib.resume()
  assert.equal(api.checkpoint(),null)
  await refreshing
  live.credits++
  await api.write(api.checkpoint())
  assert.equal(entries[1].payload.credits,6)
})
test('failed writes cannot be silently retried against a replacement pilot',async()=>{
  const {api,legacy,entries}=mock()
  const lib=pilotLibrary(C,api,legacy)
  await lib.load(()=>null)
  await lib.write(0,C.pilot('Ivy'))
  const write=api.write
  api.write=async()=>{throw {code:'STALE'}}
  await assert.rejects(lib.write(0,C.pilot('New')))
  api.write=write
  await assert.rejects(lib.write(0,C.pilot('New')))
  assert.equal(entries[0].payload.name,'Ivy')
})
