'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const { test } = require('node:test')
const { createHash, randomUUID } = require('node:crypto')
const root = fs.existsSync(path.join(__dirname, 'SaveCodec.js')) ? __dirname :
  path.resolve(__dirname, '../../Resources')
const source = name => require(path.join(root, name + '.js'))
const sha = s => createHash('sha256').update(s).digest('hex')
const codec = source('SaveCodec')(sha)
const validator = source('SaveValidator')(codec)
const plan = source('SavePlanner')(codec, validator)
const make = source('SaveCatalog')
const fixture = name => fs.readFileSync(path.join(__dirname,'fixtures',name+'.json'),'utf8')
const cases = JSON.parse(fixture('cases'))
const [single, campaign, adventure, shared, comet] = cases.models.map(({ fixture: name,...c }) =>
  ({ ...c, rules: fixture(name), api: 1, title: c.id, schema: 1, source: 'bundled', version: '4.0.1' }))
const samples = [1,2,3].map(n => fixture('ivy-0' + n))
const [r1,r2,r3] = samples.map(s => codec.open(s).entries[0])
const { canonical, parse, pack, open, stamp, fingerprint, validateEntry } = codec

function model(c = comet, init = true, converters = plan) {
  let data = new Map()
  const control = { writes: 0, remaining: Infinity, space: 2 ** 40, time: '2026-12-25T19:30:00.000Z' }
  const io = { uuid: randomUUID, sha, now: () => control.time, free: () => control.space,
    read: k => data.get(k) ?? null,
    write(k, v) {
      control.writes++
      if (--control.remaining < 0) throw Error('IO')
      if (v === null) data.delete(k)
      else data.set(k,v)
      return true
    } }
  let db = make(io, codec, validator, converters)
  const empty = c.id === comet.id ? Array(6).fill(null) : []
  const tx = (fn) => {
    const old = data
    data = new Map(old)
    try { return fn() } catch (e) { data = old; throw e }
  }
  if (init) tx(() => db.adopt(c, empty))
  const snapshot = () => db.snapshot(c.id)
  const game = req => tx(() => db.game(c, req))
  const list = () => game({ method: 'list' })
  const read = slot => game({ method: 'read', slot })
  const write = (slot, payload, label = payload.name || null, token = list()[slot-1].token) =>
    game({ method: 'write', slot, token, label, payload })
  const send = (...selection) => {
    const output = []
    tx(() => db.exportRecords(c.id, snapshot().generation, selection, t => output.push(t)))
    return output
  }
  const preview = (...input) => {
    const store = new Map()
    const review = db.preview(c, input.map(s => open(s)), item => store.set(item.revisionId, item))
    const apply = (choices, confirm = true) => {
      const result = tx(() => db.apply(c, review, choices, k => store.get(k), confirm))
      tx(() => db.prune(c.id, result.operation))
      return result
    }
    const first = review.rows[0]
    const choose = (action, slot, pin = false) => apply([{ key: first.key, action, slot, pin }])
    return { ...review, first, apply, choose, store }
  }
  const manage = (action, slot, key, pin) => {
    tx(() => db.manage(c, { action, slot, key, pin, generation: snapshot().generation }, true))
    tx(() => db.prune(c.id, snapshot().generation))
  }
  return { c, control, empty, tx, snapshot, list, read, write, send, manage, preview, game,
    reopen() { db = make(io, codec, validator, converters) }, get db() { return db },
    bytes() { return [...data].sort().map(([k,v]) => [k,sha(v)]) } }
}

test('S01 exact frozen packages, canonical UTF-16 ordering, fractions and placement', () => {
  cases.examples.forEach((expected,i) => {
    const text = samples[i], pkg = open(text), entry = pkg.entries[0]
    assert.equal(Buffer.byteLength(text),expected.bytes)
    assert.equal(entry.slot, expected.slot)
    assert.equal(entry.revisionId,expected.revision)
    assert.equal(pkg.sha256, expected.checksum)
    assert.equal(fingerprint(pkg.cartridgeId,entry), expected.state)
    assert.equal(canonical(open(JSON.stringify(pkg,null,2))), text)
    assert.equal(pack(comet.id,comet.model,[entry]), text)
  })
  const moved = open(pack(comet.id,comet.model,[{ ...r1,slot:5 }]))
  assert.equal(moved.sha256,'503977898e33e82a41663372de37ada561693542978874a98a34f64d77b6e43e')
  assert.equal(moved.entries[0].revisionId,r1.revisionId)
  assert.equal(canonical({ '\ue000':0, '🌏':1, '2':2, '10':10, 'é':0, 'é':3 }),
    '{"10":10,"2":2,"é":3,"é":0,"🌏":1,"":0}')
  assert.equal(canonical([,-0,0.1,1e-7,5e-324]),'[null,0,0.1,1e-7,5e-324]')
  assert.equal(canonical(parse('{"__proto__":{"x":1},"constructor":0}')),'{"__proto__":{"x":1},"constructor":0}')
  assert.equal({}.x,undefined)
})

test('S07 strict parser, closed keys, labels, bad ancestry, edited metadata and prototype isolation', () => {
  for (const text of ['{"a":1,"\\u0061":2}', '[{"x":0,"x":1}]', '{"x":null,}', '[NaN]',
    '01', '-1e-9999','1e9999','9007199254740992','"\\ud800"','"\\udc00"','"\\uffff"',
    '"\\ufdd0"', '"\\udbff\\udfff"', '\ufeff{}', '[]true', '[.1]', '1.', '1e', 'true\\n',
    '['.repeat(33)+']'.repeat(33), '{"'+'a'.repeat(257)+'":1}', '"'+ 'a'.repeat(1048577) + '"']) {
    assert.throws(() => parse(text))
  }
  assert.equal(parse('['.repeat(32)+']'.repeat(32)).length,1)
  for (const n of [0,1,127,128,129,65536]) {
    for (const suffix of ['', '\\', '"', '\n', '\\\\"', 'Ω', '🌏', 'é']) {
      const value = 'a'.repeat(n) + suffix
      assert.equal(codec.bytes(value),Buffer.byteLength(value))
      assert.equal(parse(JSON.stringify(value)),value)
    }
    for (const end of ['\\','\\"','\\u00','\u0001"', '\ufdd0"']) {
      assert.throws(() => parse('"'+'x'.repeat(n)+end))
    }
  }
  assert.equal(parse('"\\u0061\\u0062"',32,2,2,2),'ab')
  assert.throws(()=>parse('"\\u0061\\u0062"',32,2,2,1))
  const bounded = validator.compile('{"type":"object","properties":{"s":{"type":"string","maxLength":2}},"additionalProperties":false}')
  assert.equal(bounded({s:'🌏🌏'}),true)
  assert.equal(bounded({s:'🌏🍒a'}),false)
  assert.throws(() => parse('[0,0]',10,2,2))
  assert.throws(() => open(samples[0].replace('Ivy','Eve')))
  const {sha256,...body} = open(samples[0])
  for (const changes of [{ extra: 1 }, {version: 1}, {version: 3}, {model:'shared'}, {cartridgeId:'a..b'}]) {
    assert.throws(() => open(codec.signed({...body,...changes})))
  }
  for (const change of [{ label:'a\u202ex' }, { label:'\t' }, { savedAt:'2026-02-29T00:00:00.000Z' },
    {extra:true}, {schema:0}, {slot:0}, {base:r1.revisionId}, {lineage:[sha('bad')]}, {saveId:randomUUID()}]) {
    assert.throws(() => open(codec.signed({ ...body,entries:[{ ...r1,...change }] })))
  }
  for (const invalid of ['{"type":"object","$ref":"file:x"}', '{"type":"object","properties":{}}',
    '{"type":"array","items":{}}','{"type":"object","properties":{"x":{"type":"string"}},"additionalProperties":false}']) {
    assert.throws(() => validator.compile(invalid))
  }
})

test('S02/S03/S04/S05 Ivy returns without consuming another file or changing a neighbor', () => {
  const a = model(), b = model()
  for (const [d,index] of [[a,2],[b,5]]) {
    for (let slot=1; slot<=6; slot++) if (slot !== index) d.write(slot,{...r1.payload,name:'Other '+slot})
    d.preview(samples[0]).choose('add',index)
  }
  const before = a.list()
  const plan = a.preview(samples[1],samples[1])
  assert.equal(plan.rows.length,1)
  assert.equal(plan.first.count,2)
  assert.deepEqual(plan.first.suggested,{action:'advance',slot:2})
  assert.throws(() => plan.choose('advance',1))
  plan.choose('advance',2)
  assert.deepEqual(a.list().filter(x=>x.slot!==2),before.filter(x=>x.slot!==2))
  assert.equal(a.read(2).entry.payload.live.pilots[0].score,12900)
  assert.equal(a.snapshot().history[0].record.revisionId,r1.revisionId)
  b.preview(samples[1]).choose('advance',5)
  b.preview(samples[2]).choose('advance',5)
  assert.equal(b.read(5).entry.payload.credits,113)
  assert.equal(b.preview(samples[2]).first.kind,'Already here')
  assert.throws(() => b.preview(pack('wrong.id',comet.model,[r1])))
  const other = model()
  assert.throws(() => other.db.ready({...comet,source:'other'}))
  assert.throws(() => other.db.ready({...comet,slots:1}))
  assert.throws(() => other.db.ready(comet,b.snapshot().generation))
})

test('S08/S09 stale generation, empty reuse, interrupted commit, no implicit confirmation', () => {
  const d = model()
  const first = d.list()[1]
  const plan = d.preview(samples[0])
  const frozen = d.bytes()
  const changes = [{key:r1.revisionId,slot:2,action:'add'}]
  assert.throws(()=>plan.apply(changes,false))
  assert.deepEqual(d.bytes(),frozen)
  d.control.space=1
  assert.throws(()=>plan.apply(changes), /QUOTA/)
  d.control.space=2**40
  d.control.remaining=1
  assert.throws(()=>plan.apply(changes))
  d.reopen()
  assert.deepEqual(d.bytes(),frozen)
  d.control.remaining=Infinity
  const written = d.write(2,r1.payload)
  assert.throws(()=>d.game({method:'erase',slot:2,token:written.token}),/CANCELLED/)
  d.manage('erase',2)
  assert.throws(()=>plan.apply(changes),/STALE/)
  assert.throws(()=>d.write(2,r1.payload,'Ivy',first.token),/STALE/)
  assert.equal(d.read(2).entry,null)
  assert.equal(d.snapshot().history.length,1)
})

test('S12/S14 full devices with clock skew, 200 handoffs, sealed ancestry, retention and replay', () => {
  // These are synthetic catalogs, never hardware evidence.
  for (const orders of [[2,5], [2,5,4]]) {
    const devices = orders.map((slot,i) => {
      const d = model()
      d.control.time = ['2027-08-12','2010-06-09','2025-07-22'][i] + 'T00:00:00.000Z'
      d.preview(samples[0]).choose('add', slot)
      for (let j=1;j<=6;j++) if (j !== slot) d.write(j,{ ...r1.payload, name: 'Other ' + j })
      const others = () => d.snapshot().slots.filter(s => s.slot !== slot)
      d.manage('snapshot',slot,null,true)
      return { d, slot, others, before: others() }
    })
    for (let i=0;i<100;i++) {
      const { d: from, slot } = devices[i % orders.length]
      const { d: to, slot: dest } = devices[(i+1) % orders.length]
      const displaced = to.read(dest).entry, history = from.snapshot().history.length
      let token = from.list()[slot-1].token
      for (let j=0;j<12;j++) {
        token = from.write(slot, { ...r1.payload, credits: i*12+j+1 }, 'Ivy', token).token
      }
      assert.equal(from.snapshot().history.length, history)
      const [transfer] = from.send(slot)
      const review = to.preview(transfer,transfer)
      assert.equal(review.rows.length,1)
      assert.deepEqual(review.first.suggested,{ action: 'advance', slot: dest })
      review.choose('advance',dest)
      to.reopen()
      const snapshot = to.snapshot()
      assert.equal(snapshot.slots.filter(s => s.record.saveId === r1.saveId).length,1)
      assert.equal(snapshot.slots[dest-1].record.saveId,r1.saveId)
      assert.equal(snapshot.history[0].record.revisionId,displaced.revisionId)
      assert(snapshot.history.filter(h => !h.pinned).length <= 10)
      assert(snapshot.history.some(h => h.pinned && h.record.revisionId === r1.revisionId))
      const writes = to.control.writes
      assert.equal(to.preview(transfer).first.kind,'Already here')
      assert.equal(to.control.writes,writes)
      assert.equal(to.read(dest).entry.lineage.length,Math.min(64,i+1))
    }
    for (const { d, slot, others, before } of devices) {
      assert.deepEqual(others(), before)
      const active = d.read(slot).entry
      const past = d.snapshot().history.at(-1).record
      const [file] = d.send(past.revisionId)
      assert.equal(open(file).entries[0].revisionId, past.revisionId)
      d.control.space = 0
      const prior = d.bytes()
      assert.throws(() => d.manage('restore',slot,past.revisionId),{ code: 'QUOTA' })
      assert.deepEqual(d.bytes(),prior)
      d.control.space = 2 ** 40
      d.manage('restore',slot,past.revisionId)
      const restored = d.read(slot).entry
      assert.equal(fingerprint(comet.id,restored),past.state)
      assert.equal(restored.lineage.at(-1),fingerprint(comet.id,active))
      d.manage('restore',slot,active.revisionId)
      assert.equal(fingerprint(comet.id,d.read(slot).entry),fingerprint(comet.id,active))
      assert.equal(d.preview(samples[0]).first.suggested,null)
    }
  }
})

test('S06/S11 approved read-only inventory, Fern, failure, changed source and erase never resurrect', () => {
  const fern = { ...r1.payload, name:'Fern', credits:123, wins:Array(12).fill(7),
    best:Array.from({length:12},(_,i)=>1000+i),
    ghosts:Array.from({length:12},(_,i)=>({ lanes:[20+i],scores:[100+i] })),
    live:{ ...r2.payload.live, level:10, seconds:210, t:42, sector:1, world:1 } }
  delete fern.circuit
  delete fern.live.layout
  const values = [null,canonical(fern),'{"bad":true}',canonical({circuit:9}),null,null]
  const raw = JSON.stringify(values), d = model(comet,false)
  const review = () => d.db.review(comet,values)
  const accept = consent => d.tx(() => d.db.adopt(comet,values,consent))
  assert.equal(review().blocked,2)
  assert.throws(()=>accept(),{code:'CANCELLED'})
  assert.deepEqual(d.bytes(),[])
  assert.throws(()=>d.db.review(comet,[]))
  d.control.remaining=2
  assert.throws(()=>accept(review().digest))
  assert.deepEqual(d.bytes(),[])
  d.reopen()
  d.control.remaining=Infinity
  accept(review().digest)
  const p = d.read(2).entry.payload
  assert.equal(p.best[13],1011)
  assert.equal(p.live.level,12)
  assert.equal(p.live.layout,undefined)
  assert.equal(p.wins[2],null)
  assert.equal(p.wins[5],null)
  assert.equal(p.wins.filter(n=>n===7).length,12)
  assert.equal(p.openThrough,13)
  assert.equal(canonical(validator.migratePilot(canonical(p))),canonical(p))
  assert.equal(d.list()[2].status,'damaged')
  assert.equal(d.list()[3].status,'unsupported')
  assert.throws(()=>d.write(3,r1.payload))
  d.manage('erase',2)
  d.reopen()
  const before = d.bytes()
  accept()
  assert.deepEqual(d.bytes(),before)
  assert.equal(d.read(2).entry,null)
  assert.equal(JSON.stringify(values),raw)
  values[1]=canonical(r1.payload)
  const stale=review()
  values[1]=canonical(r3.payload)
  assert.throws(()=>accept(stale.digest))
  accept(review().digest)
  assert(d.snapshot().history[0].pinned)
  assert.equal(d.read(2).entry,null)
  assert.throws(()=>d.db.review({...comet,schema:2},values),{code:'UNSUPPORTED'})
  const moved = {...comet,source:'another signed installation'}
  assert(d.db.review(moved,values).sourceChanged)
  assert.throws(()=>d.db.ready(moved))
})

test('S04/S13 competing progress, unrelated ancestors, a fork, retirement and prior receipts', () => {
  const a = model(), b = model()
  for (const d of [a,b]) d.preview(samples[0]).choose('add',2)
  a.write(2,{ ...r1.payload,credits:45 })
  const incoming=a.preview(samples[1])
  assert.equal(incoming.first.kind,'Different progress')
  assert.equal(incoming.first.suggested,null)
  const [branch] = a.send(2)
  const divergent = b.preview(samples[1],branch)
  assert(divergent.rows.every(r=>r.suggested === null))
  assert.throws(()=>divergent.apply(divergent.rows.map(r=>({key:r.key,action:'advance',slot:2}))))
  a.preview(samples[1]).choose('copy',3)
  const copy = a.read(3).entry
  assert.notEqual(copy.saveId,r1.saveId)
  assert.deepEqual(copy.lineage,[])
  assert.equal(a.preview(samples[1]).first.kind,'Already here')
  a.write(3,{ ...r1.payload, credits:17 })
  assert.equal(a.preview(samples[1]).first.kind,'Previously imported')
  const root = stamp(comet.id,comet.model,{ ...r3,payload:{ ...r1.payload,credits:99 } })
  const unrelated=a.preview(pack(comet.id,comet.model,[root]))
  assert.equal(unrelated.first.kind,'Cannot verify continuation')
  assert(!unrelated.first.actions.includes('incoming'))
  b.manage('erase',2)
  assert.equal(b.preview(samples[1]).first.kind,'Retired save')
  b.manage('restore',1,r1.revisionId)
  assert.notEqual(b.read(1).entry.saveId,r1.saveId)
  assert.equal(b.preview(samples[0]).first.kind,'Previously imported')
})

test('S05/S06/S16 detached schema chain, one file, campaigns and adventures', () => {
  const source = model(single)
  source.write(1,{score:1})
  const [file] = source.send(1)
  const v2={...single,schema:2}
  const step={ id:single.id,from:1,to:2,before:single.rules,after:single.rules,
    convert(p){p.score++;return p} }
  assert.match(model(v2).preview(file).first.kind,/Unsupported/)
  const bad = savePlannerWith({...step,convert:()=>({score:-1})})
  assert.match(model(v2,true,bad).preview(file).first.kind,/Invalid/)
  function savePlannerWith(s){return sourceModule()(codec,validator,[s])}
  function sourceModule(){return require(path.join(root,'SavePlanner.js'))}
  const d=model(v2,true,savePlannerWith(step))
  d.preview(file).choose('add',1)
  assert.equal(d.read(1).entry.payload.score,2)
  assert.equal(source.read(1).entry.payload.score,1)
  assert.equal(d.preview(file).first.kind,'Already here')
  assert.match(source.preview(d.send(1)[0]).first.kind,/Unsupported/)
  const other=model(single)
  other.write(1,{score:4})
  assert.equal(source.preview(other.send(1)[0]).first.kind,'No empty files')
  for (const c of [campaign,adventure]) {
    const game=model(c), receiver=model(c)
    for(let i=1;i<=6;i++) {
      const name='Cafe\u0301 '+i
      game.write(i,c===campaign?{name,xp:i,party:['A','B'],route:[1],room:3}:
        {name,home:'Tower',checkpoint:i,inventory:['key'],journal:[1],rewarded:true})
    }
    const [text]=game.send(1,2,3,4,5,6)
    const preview=receiver.preview(text)
    preview.apply(preview.rows.map(r=>({key:r.key,...r.suggested})))
    const backup=receiver.bytes()
    const changed=open(text).entries.map(e=>({...e,savedAt:null}))
    assert(receiver.preview(pack(c.id,c.model,changed)).rows.every(r=>r.kind==='Already here'))
    assert.deepEqual(receiver.bytes(),backup)
    assert.equal(canonical(game.read(6).entry),canonical(receiver.read(6).entry))
  }
})

test('S15/S16 one intact 12-player scorebook with linked rooms and reversible switching', () => {
  const a=model(shared), b=model(shared)
  const players=Array.from({length:12},(_,i)=>({id:'p'+i,name:'Player '+i,score:i}))
  const book={ players,rooms:[{version:1,players:players.map(p=>p.id)}],records:[{player:'p5',points:5}],unlocks:['stage 2'] }
  a.write(1,book)
  b.write(1,{...book,notes:['x'.repeat(codec.MiB),'more']})
  assert.throws(()=>b.write(1,{...book,records:[{player:'missing',points:1}]}))
  assert.throws(()=>b.write(1,players[0]))
  const [text]=b.send(1)
  assert(text.length>codec.MiB)
  const review=a.preview(text)
  assert.deepEqual(review.first.actions,['archive','switch'])
  assert.equal(review.first.suggested,null)
  review.choose('switch',1)
  assert.equal(a.list().length,1)
  assert.equal(a.snapshot().slots[0].record.players.length,12)
  a.manage('switch',1,a.snapshot().history[0].record.revisionId)
  assert.equal(canonical(a.read(1).entry.payload),canonical(book))
  assert.equal(a.preview(text).first.kind,'Previously imported')
})
test('S07/S16/S18 boundary sizes, bounded validators and closed backup index', () => {
  const n=codec.MiB
  for(const bad of [{type:'object'}, {type:'array'}, {type:'object',properties:{x:{type:'string'}},additionalProperties:false},
    {type:'object',properties:{},additionalProperties:false,$ref:'file:///'}, {type:'object',properties:{a:{type:'number',pattern:'a'}},additionalProperties:false}]) {
    assert.throws(()=>validator.compile(JSON.stringify(bad)))
  }
  const payload={x:Array(8).fill('x'.repeat(n))}
  const total=8*n
  payload.x[0]=payload.x[0].slice(canonical(payload).length-total)
  assert.equal(canonical(payload,total).length,total)
  payload.x[0]+='x'
  assert.throws(()=>canonical(payload,total))
  const full=samples[0].padEnd(16*n)
  assert.equal(open(full).entries.length,1)
  assert.throws(()=>open(full+' '))
  const members=samples.map(text=>({cartridgeId:comet.id,bytes:text.length,sha256:sha(text)}))
  const excluded=[{cartridgeId:single.id,reason:'game-managed'}]
  const index=codec.backup(members,excluded)
  assert.equal(codec.index(index).members.length,3)
  assert.throws(()=>codec.index(index.replace('644','645')))
  assert.throws(()=>codec.backup([],[]))
  assert.throws(()=>codec.backup([...members,{...members[0],file:'../x'}],[]))
  assert.throws(()=>codec.backup(Array(513).fill(members[0]),[]))
})

function harness(initial = {}) {
  const state={data:new Map(),members:[],free:2**40,...initial}
  const host={uuid:randomUUID,sha,now:()=> '2026-12-25T19:30:00.000Z',free:()=>state.free,
    member:i=>state.members[i],emit(i,text){state.members[i]=text;return true},
    read:k=>state.data.get(k)??null,write(k,v){
      if (state.failWrite && --state.failWrite===0) throw Error('Interrupted')
      if(v===null)state.data.delete(k);else state.data.set(k,v)
      return true
    }}
  if (initial.currentSource) host.currentSource=initial.currentSource
  const service=source('SaveService')(host)
  const run=command=>{
    const before=new Map(state.data)
    try { return service(command) }
    catch (error) { state.data=before;throw error }
  }
  const begin=c=>{
    const session=randomUUID()
    const call=(op,extra={})=>run({op,session,...extra})
    run({op:'begin',id:c.id,session,c})
    const send=(request,confirmed=false)=>call('message',{text:JSON.stringify({session,request}),confirmed})
    return {session,send,call}
  }
  const start=(c,values=[])=>{
    const link=begin(c)
    link.send({method:'inventory',values},true)
    link.send({method:'adopt',values})
    return link
  }
  const env={games:[single,shared,comet].map(c=>({id:c.id,title:c.title,c,size:20000,version:c.version})),
    photos:{items:[{id:randomUUID(),gameID:comet.id,title:'First flight',detail:'1280 × 720',
      date:'Dec 26, 2026',captured:10,saved:10,revision:'original',bytes:82041}],skipped:0}}
  env.games.push({id:'example.old',title:'Old',size:1})
  let view
  function act(action,extra={}) {
    view=run({op:'desk',action,env,screen:view?.screen,nonce:view?.effect?.nonce,desktop:true,...extra})
    return view
  }
  const screen=(section,id)=>act('open',{section,id})
  const choose=(label,desktop=true)=>{
    const index=view.rows.findIndex(r=>r.label.startsWith(label))
    assert(index>=0, 'Missing '+label+' on '+view.title+' among '+view.rows.map(r=>r.label).join(', '))
    return act('choose',{index,desktop})
  }
  return {run,begin,start,act,screen,choose,env,state,get view(){return view}}
}

test('S06 clean pilots need two matching reads and produce one host receipt only after adoption',()=>{
  for (const n of [0,1,2]) {
    const d=harness()
    const values=[null,n ? canonical(r1.payload) : null,null,n===2 ? canonical(r2.payload) : null,null,null]
    const first=d.begin(comet)
    assert.throws(()=>first.send({method:'adopt',values}),{code:'STALE'})
    assert.deepEqual(first.send({method:'inventory',values}),{value:true})
    assert.equal(d.state.data.size,0)
    const result=first.send({method:'adopt',values})
    // Mac identifies the host-only envelope before parsing a potentially large game response.
    assert.equal(JSON.stringify(result),JSON.stringify(n ? {value:true,imported:n} : {value:true}))
    const rows=first.send({method:'list'}).value
    assert.equal(rows.filter(x=>x.status==='ready').length,n)
    if (n) assert.equal(canonical(first.send({method:'read',slot:2}).value.entry.payload),values[1])
    assert.throws(()=>first.send({method:'adopt',values}),{code:'STALE'})
    first.call('end')
    const again=d.begin(comet)
    for (const method of ['inventory','adopt']) assert.deepEqual(again.send({method,values}),{value:true})
    assert.deepEqual(again.send({method:'list'}).value,rows)
    again.call('end')
  }
})

test('S06 automatic import never commits a mismatch or reports success on a storage failure',()=>{
  const d=harness(),{send}=d.begin(comet)
  const values=[canonical(r1.payload),null,null,null,null,null]
  assert.deepEqual(send({method:'inventory',values}),{value:true})
  const changed=[...values]
  changed[0]=canonical(r2.payload)
  assert.throws(()=>send({method:'adopt',values:changed}),{code:'STALE'})
  d.state.free=1
  assert.throws(()=>send({method:'adopt',values}),{code:'QUOTA'})
  assert.equal(d.state.data.size,0)
  assert.throws(()=>send({method:'list'}),{code:'BUSY'})
})

test('S06 problems name the affected files, cancel is lossless and later changes never replace play',()=>{
  const d=harness()
  const values=[canonical(r1.payload),'?',canonical({circuit:9}),null,null,null]
  const first=d.begin(comet)
  const review=first.send({method:'inventory',values})
  assert.equal(review.ask,'adopt')
  assert.match(review.reason,/File 2 may be damaged/)
  assert.match(review.reason,/File 3 uses a format/)
  assert.match(review.reason,/New saves cannot use those slots/)
  assert.match(review.reason,/1 readable file/)
  assert.doesNotMatch(review.reason,/Ivy|0 protected/)
  assert.throws(()=>first.send({method:'adopt',values}),{code:'STALE'})
  assert.deepEqual(first.call('cancel',{legacy:true}),{error:'LEGACY'})
  first.call('end')
  assert.equal(d.state.data.size,0)
  const approved=d.begin(comet)
  assert.throws(()=>approved.send({method:'inventory',values},true),{code:'STALE'})
  assert.equal(approved.send({method:'inventory',values}).ask,'adopt')
  approved.send({method:'inventory',values},true)
  assert.deepEqual(approved.send({method:'adopt',values}),{value:true})
  approved.call('end')
  const later=d.begin(comet)
  values[0]=canonical(r2.payload)
  const prompt=later.send({method:'inventory',values})
  assert.equal(prompt.ask,'adopt')
  assert.match(prompt.reason,/pinned copies in History/)
  later.send({method:'inventory',values},true)
  assert.deepEqual(later.send({method:'adopt',values}),{value:true})
  assert.equal(canonical(later.send({method:'read',slot:1}).value.entry.payload),canonical(r1.payload))
  later.call('end')
  const moved=d.begin({...comet,source:'different game source'})
  assert.match(moved.send({method:'inventory',values}).reason,/trust this replacement game/)
  assert.deepEqual(moved.call('cancel',{legacy:true}),{error:'CANCELLED'})
})

test('S06 one unreadable file explains the unavailable slot and leaves the original active on Cancel',()=>{
  const d=harness(),{send,call}=d.begin(comet)
  const review=send({method:'inventory',values:[null,null,'?',null,null,null]})
  assert.equal(review.ask,'adopt')
  assert.match(review.reason,/File 3 may be damaged\. New saves cannot use that slot\./)
  assert.match(review.reason,/No files can be imported/)
  assert.deepEqual(call('cancel',{legacy:true}),{error:'LEGACY'})
  assert.equal(d.state.data.size,0)
})

test('S08/S11 main frame service binds authority, checkpoints advance a single accepted chain and late calls fail',async()=>{
  const d=harness()
  const session=randomUUID(),options={id:single.id,saves:{session,capacity:1,schema:1,model:'independent'}}
  const run=(op,extra={})=>d.run({session,op,...extra})
  run('begin',{id:single.id,c:single})
  assert.throws(()=>run('begin',{id:single.id,c:single,session:randomUUID()}),{code:'BUSY'})
  const bridge=source('SaveBridge')(options,async text=>JSON.stringify(run('message',{text})),()=>false)
  const {api}=bridge
  assert(Object.isFrozen(api))
  assert.deepEqual(Object.keys(api).sort(),
    ['capacity','erase','list','model','read','schema','setCheckpointProvider','version','write'])
  assert.deepEqual([api.version,api.model,api.capacity,api.schema],[1,'independent',1,1])
  const rows=await api.list()
  assert.deepEqual(Object.keys(rows[0]).sort(),['label','savedAt','slot','status','token'])
  const req={slot:1,token:rows[0].token,label:'Test',payload:{score:9}}
  for (const extra of [Infinity, NaN, undefined, 1n, () => null, Symbol('unserializable')]) {
    await assert.rejects(api.write({...req,payload:{score:9,extra}}),{code:'INVALID'})
  }
  assert.deepEqual(await api.list(),rows)
  const job=api.write(req)
  api.setCheckpointProvider(()=>({...req,payload:{score:10}}))
  assert(run('freeze'))
  run('checkpoint',{text:bridge.checkpoint()})
  const ack=await job
  assert.deepEqual(Object.keys(ack).sort(),['saveId','savedAt','token'])
  assert.throws(()=>run('checkpoint',{text:bridge.checkpoint()}))
  await assert.rejects(api.list())
  run('resume')
  assert.equal((await api.read(1)).entry.payload.score,10)
  await assert.rejects(api.write({...req,saveId:randomUUID()}))
  assert.throws(()=>run('message',{text:JSON.stringify({session:randomUUID(),request:{method:'list'}})}))
  run('freeze')
  assert.throws(()=>run('checkpoint',{text:bridge.checkpoint()}),{code:'STALE'})
  run('failure')
  run('end')
  assert(d.run({op:'snapshot',id:single.id}).warning)
  assert.throws(()=>run('message',{text:bridge.checkpoint()}),{code:'STALE'})
  assert.throws(()=>run('begin',{id:single.id}),{code:'DOWNGRADE'})
})
test('S10/S17 both entry points, space, gallery, history, uninstalled, active game and controller restrictions',()=>{
  const d=harness()
  const session=d.start(comet,[null,canonical(r1.payload),null,null,null,null])
  d.screen('all')
  assert(d.choose(comet.id,false).detail.includes('Close game'))
  session.call('end')
  const game=d.env.games.find(g=>g.id===comet.id)
  game.size=13691010
  const first=d.screen('game',comet.id).rows[0]
  assert.equal(first.detail,'Not played yet · v'+game.version)
  assert.equal(first.value,'13.1 MB')
  game.playedOn='Dec 26, 2026'
  const played=d.screen('game',comet.id).rows[0]
  assert.equal(played.detail,'Last played Dec 26, 2026 · v'+game.version)
  assert.equal(played.value,first.value)
  const details=d.choose('File 02',false)
  assert.match(details.detail,/bytes/)
  assert.equal(d.choose('Delete save',false).title,'Mouse or keyboard required')
  d.act('back')
  const request=d.choose('Pin a snapshot')
  assert.equal(request.effect.type,'ask')
  assert.throws(()=>d.act('confirm',{desktop:false}),{code:'CANCELLED'})
  d.act('cancel')
  d.choose('Pin a snapshot')
  d.act('confirm')
  d.choose('Save History',false)
  assert.match(d.view.rows[0].label,/Pinned/)
  d.screen('storage')
  d.choose('Gallery',false)
  assert.equal(d.choose('First flight',false).rows[0].value,'80.1 KB')
  assert.match(d.choose('Dec 26',false).detail,/82,041 bytes/)
  assert(!d.choose('Delete screenshot',false).effect)
  d.env.games=d.env.games.filter(g=>g.id!==comet.id)
  d.screen('removed')
  d.choose(comet.id)
  d.choose('File 02')
  assert(d.view.rows.some(r=>r.label==='Export save'))
  assert(!d.view.rows.some(r=>r.label==='Delete save'))
  d.screen('import')
  assert(!d.choose('Choose save',false).effect)
})
test('Gallery groups by origin ID, combines renamed games and console screens, and sorts exact sums',()=>{
  const d=harness()
  const [base]=d.env.photos.items
  const shot=(gameID,title,bytes,captured)=>({...base,id:randomUUID(),gameID,title,bytes,captured})
  const images=[
    shot('a.one','Old name',1024,1),shot('a.one','Shared title',2048,2),
    shot('a.two','Shared title',4096,2),shot('b.sky','Aster',500,4),
    shot('','TeleOS · Home',300,3),shot('','TeleOS · Settings',500,5),shot('','TeleOS · Stats',300,1)]
  d.env.photos={items:images,skipped:2}
  const total=d.screen('storage').rows[0]
  assert.equal(total.value,'8.6 KB')
  assert.match(total.detail,/7 screenshots · 2 unreadable or duplicate/)
  d.choose('Gallery',false)
  const groups=()=>d.view.rows.filter(r=>r.icon==='game'||r.icon==='photos')
  assert.equal(d.view.detail,total.detail+' · '+total.value)
  assert.deepEqual(groups().map(r=>r.game),['a.two','a.one',undefined,'b.sky'])
  assert.deepEqual(groups().map(r=>r.value),['4.0 KB','3.0 KB','1.1 KB','500 B'])
  assert.equal(groups()[1].label,'Shared title')
  assert.match(groups()[1].detail,/2 screenshots · a.one/)
  d.choose('Sort by',false)
  assert.deepEqual(groups().map(r=>r.game),[undefined,'a.one','b.sky','a.two'])
  d.choose('Sort by',false)
  assert.deepEqual(groups().map(r=>r.game),['b.sky','a.one','a.two',undefined])
  d.choose('TeleOS',false)
  assert.match(d.view.detail,/3 screenshots/)
  assert.equal(d.view.rows[0].photo,images[5].id)
  assert.equal(d.choose('Export screenshots',false).title,'Mouse or keyboard required')
  d.act('back')
  assert.equal(d.choose('Delete all',false).title,'Mouse or keyboard required')
  d.act('back')
  d.act('back')
  d.choose('Shared title',false)
  assert.equal(d.view.rows[0].photo,images[1].id)
  assert.equal(d.choose('Export screenshots').effect.type,'ask')
  assert.deepEqual(d.act('confirm').effect.ids,[images[1].id,images[0].id])
  d.act('result',{title:'Gallery exported',detail:'2 screenshots'})
  d.act('back')
  const warning=d.choose('Delete all').effect
  assert.match(warning.title,/Delete 2 screenshots/)
  assert.match(warning.reason,/Shared title \(a\.one\) · 3.0 KB/)
  assert.match(warning.reason,/cannot be undone/)
  d.act('cancel')
  d.choose('Delete all')
  images[0].revision='changed'
  assert.throws(()=>d.act('confirm'),{code:'STALE'})
  d.act('cancel')
  d.choose('Delete all')
  images.push(shot('a.one','Shared title',100,6))
  assert.throws(()=>d.act('confirm'),{code:'STALE'})
  d.act('cancel')
  d.choose('Delete all')
  const effect=d.act('confirm').effect
  assert.equal(effect.type,'galleryDeleteGroup')
  assert.equal(effect.gameID,'a.one')
  assert.deepEqual(new Set(effect.ids),new Set(images.filter(item=>item.gameID==='a.one').map(item=>item.id)))
  d.env.photos.items=images.filter(item=>item.gameID!=='a.one')
  d.act('result',{title:'Screenshots deleted',detail:'3 screenshots'})
  assert.equal(d.act('back').title,'Gallery')
  assert.equal(groups().length,3)
  assert.ok(groups().some(r=>r.game==='a.two'))
})

test('Large galleries only return thumbnails for one page, with scope checked across every page',()=>{
  const d=harness()
  const [base]=d.env.photos.items
  const items=d.env.photos.items=Array.from({length:1000},(_,i)=>({...base,id:randomUUID(),captured:i,
    saved:i,gameID:'example.game'+i%5,title:'Game '+i%5,date:'Time '+i}))
  d.screen('gallery')
  assert.equal(d.view.rows.length,8)
  assert.equal(d.view.rows.filter(r=>r.photo).length,0)
  d.choose('Game 4',false)
  assert.match(d.view.detail,/200 screenshots · .*Page 1 of 17/)
  assert.equal(d.view.rows.filter(r=>r.photo).length,12)
  assert.equal(d.view.rows[0].photo,items[999].id)
  d.choose('Next page',false)
  assert.equal(d.view.rows[d.view.focus].photo,items[939].id)
  d.choose('Previous page',false)
  assert.equal(d.view.rows[d.view.focus].photo,items[999].id)
  for(let i=1;i<17;i++) d.choose('Next page',false)
  assert.equal(d.view.rows.filter(r=>r.photo).length,8)
  assert(!d.view.rows.some(r=>r.label==='Next page'))
  d.choose('Export screenshots')
  assert.equal(d.act('confirm').effect.ids.length,200)
  d.act('cancel')
  for (const item of items) item.bytes=100*1024**2
  d.act('refresh')
  d.choose('Export this page')
  assert.equal(d.act('confirm').effect.ids.length,8)
  d.act('cancel')
  d.act('back')
  assert.equal(d.choose('Export gallery').title,'Gallery too large for one export')
  d.env.photos={items:[],skipped:0}
  assert.deepEqual(d.screen('gallery').rows.map(r=>r.label),['Import gallery…'])
  d.env.photos={failed:true}
  assert.equal(d.screen('gallery').detail,'Gallery unavailable')
})

test('S18 library backup verifies every member before preview, independent confirmation, replay and tamper',()=>{
  const d=harness()
  d.start(comet,[null,canonical(r1.payload),null,null,null,null]).call('end')
  const v=d.start(single)
  const token=v.send({method:'list'}).value[0].token
  v.send({method:'write',slot:1,token,label:null,payload:{score:1}})
  v.call('end')
  const backup=d.screen('backup')
  assert.match(backup.title,/Partial/)
  assert.equal(d.choose('Create backup').effect.type,'ask')
  assert.equal(d.act('confirm').effect.type,'destination')
  const out=d.act('publish').effect
  assert.equal(out.files,2)
  assert.equal(codec.index(out.index).excluded.length,2)
  const r=harness({members:d.state.members.slice()})
  r.start(comet,Array(6).fill(null)).call('end')
  r.start(single).call('end')
  const incoming=()=>{
    r.screen('import')
    r.choose('Open backup')
    r.act('picked',{indexText:out.index,count:2})
  }
  r.state.members[1]+=' '
  assert.throws(incoming)
  r.state.members=d.state.members.slice()
  incoming()
  r.choose(comet.id)
  r.choose('Ivy')
  r.choose('Add save · File 05')
  const changes=r.choose('Review changes')
  assert.equal(changes.rows[changes.focus].label,'Cancel')
  r.choose('Import 1')
  r.act('confirm')
  assert.equal(r.run({op:'snapshot',id:comet.id}).slots[4].record.label,'Ivy')
  assert.equal(r.run({op:'snapshot',id:single.id}).slots[0].status,'empty')
  incoming()
  r.choose(comet.id)
  assert.match(r.view.rows[0].detail,/Already here/)
})
test('gallery index supports idempotent merges and refuses foreign paths or changed bytes',()=>{
  const {run}=harness()
  const item={id:randomUUID(),bytes:12,sha256:sha('hello')}
  const request={op:'gallery',members:[item]}
  const text=run({...request,action:'pack'})
  assert.equal(run({...request,text,action:'plan',local:[item]}).duplicates,1)
  assert.equal(run({...request,text,action:'plan',local:[{...item,sha256:sha('other')}]}).conflicts,1)
  assert.deepEqual(run({...request,text,action:'plan',local:[]}).include,[0])
  assert.throws(()=>run({...request,text:text.replace('12','11'),action:'open'}))
  assert.throws(()=>run({...request,action:'pack',members:[{...item,path:'../photo.png'}]}))
})

// Small protocol fixtures. The production cartridge also validates the world,
// puzzle boards, visits and per-day activity names before opening a file.
function lanternFiles() {
  const obj = (properties,required=Object.keys(properties)) =>
    ({type:'object',properties,required,additionalProperties:false})
  const str={type:'string',maxLength:32}
  const list=items=>({type:'array',items,maxItems:32})
  const rules=JSON.stringify(obj({
    calendar:obj({version:{type:'integer',const:1},days:list(obj({date:str,activities:list(str)}))}),
    journey:obj({visited:list(str),done:list(str),chapter:str,replay:{type:'null'},puzzles:obj({})})
  },[]))
  return {...single,id:'games.lantern-isles',title:'Lantern Isles',slots:6,rules}
}
const dayFile={calendar:{version:1,days:[{date:'2024-02-29',activities:['scroll','breath']}]}}
const visitFile={journey:{chapter:'blue',visited:['blue'],done:[],replay:null,puzzles:{}}}
function islandProfile(c) {
  const d=model(c,false)
  const raw=validator.groups(c).map(names=>names.map(()=>null))
  d.tx(()=>d.db.adopt(c,raw.map(()=>null),null,validator.probe(c,raw)))
  return d
}
test('S10 readable progress for one item and empty or multiple records',()=>{
  assert.equal(validator.validate(comet,{...r1.payload,credits:1}),'0/42 stars · 1 credit')
  const c=lanternFiles()
  assert.equal(validator.validate(c,visitFile,1),'0 chapters complete · 0 puzzle boards')
  assert.equal(validator.validate(c,{journey:{...visitFile.journey,done:['blue']}},1),
    '1 chapter complete · 0 puzzle boards')
  assert.equal(validator.validate(c,dayFile,4),'1 day · 2 activities · Latest 2024-02-29')
})
test('S05/S14/S16 independent calendars can move between books and never into journeys, including recovery',()=>{
  const c=lanternFiles(),a=islandProfile(c),b=islandProfile(c)
  a.write(1,visitFile,'Blue Bank')
  a.write(4,dayFile,'Mindfulness')
  assert.throws(()=>a.write(1,dayFile))
  assert.throws(()=>a.write(6,visitFile))
  assert.throws(()=>a.write(6,{...dayFile,...visitFile}))
  for(const days of [
    [{date:'2026-02-29',activities:['scroll']}],
    [{date:'2026-02-28',activities:['scroll','scroll']}],
    [...dayFile.calendar.days,...dayFile.calendar.days]
  ]) assert.throws(()=>a.write(6,{calendar:{version:1,days}}))
  const [calendar]=a.send(4)
  assert.equal(canonical(open(calendar).entries.map(x=>x.payload)),canonical([dayFile]))
  const both=b.preview(...a.send(1,4))
  assert.deepEqual(both.rows.find(r=>r.role==='journey').free,[1,2,3])
  const review=b.preview(calendar)
  assert.deepEqual(review.first.free,[4,5,6])
  assert.throws(()=>review.choose('add',1))
  review.choose('add',6)
  assert.equal(canonical(b.read(6).entry.payload),canonical(dayFile))
  assert.equal(b.read(1).entry,null)
  assert.equal(b.preview(calendar).first.kind,'Already here')
  const forged=pack(c.id,c.model,[{...open(calendar).entries[0],slot:2}])
  assert.equal(b.preview(forged).first.kind,'Invalid game data')
  b.manage('erase',6)
  const version=b.snapshot().history[0].record.revisionId
  assert.throws(()=>b.manage('restore',1,version))
  b.manage('restore',5,version)
  assert.equal(canonical(b.read(5).entry.payload),canonical(dayFile))
})
test('S06/S10/S18 exact legacy approval, reserved slots, selected calendar export and complete backup',async()=>{
  const c=lanternFiles(),d=harness()
  d.env.games=[{id:c.id,title:c.title,c,size:100}]
  let altered=false, newest=dayFile, reviewed=0
  const original=JSON.stringify({version:1,days:{'2024-02-29':['scroll','breath']}})
  const values=new Map([['lantern-isles.willow.bak','{"version":2}'],
    ['lantern-isles.alder','{"version":2,"version":4}'],
    ['lantern-isles.birch','{"version":7}'],
    ['lantern-isles.mindfulness.willow',original]])
  const windowBefore=globalThis.window, storage=Object.getOwnPropertyDescriptor(globalThis,'localStorage')
  globalThis.window=new EventTarget()
  Object.defineProperty(globalThis,'localStorage',{configurable:true,value:{getItem:key=>values.get(key)??null}})
  window.addEventListener('teleos:saves-legacy-v1',({detail:{slot,copies,propose}})=>{
    if(slot===1) {
      assert.deepEqual(copies,[null,values.get('lantern-isles.willow.bak'),null])
      propose({index:1,label:'Blue',payload:visitFile})
    } else {
      assert.equal(slot,4)
      propose({index:0,label:'Mindfulness',payload:newest})
    }
  })
  async function boot(change) {
    const session=randomUUID()
    const call=(op,rest={})=>d.run({op,session,...rest})
    call('begin',{id:c.id,c})
    const {api}=source('SaveBridge')({id:c.id,saves:{session,model:c.model,schema:1,capacity:6}},
      async text=>{
        try {
          let response=call('message',{text})
          if(response.ask){
            assert.match(response.reason,/Mindfulness dates/)
            reviewed++
            response=call('message',{text,confirmed:true})
            if(!altered) change()
            altered=true
          }
          return JSON.stringify(response)
        } catch(e) { return JSON.stringify({error:e.code}) }
      },()=>false)
    try {return await api.list()} finally {call('end')}
  }
  try {
    await assert.rejects(boot(()=>{values.set('lantern-isles.willow.bak','{"version":1}')}),{code:'STALE'})
    values.set('lantern-isles.willow.bak','{"version":2}')
    altered=false
    await assert.rejects(boot(()=>{newest={calendar:{version:1,days:[]}}}),{code:'STALE'})
    newest=dayFile
    const rows=await boot()
    assert.deepEqual(rows.map(s=>s.status),['ready','damaged','unsupported','ready','empty','empty'])
    assert.deepEqual(await boot(),rows)
    assert.equal(reviewed,3)
    assert.equal(values.get('lantern-isles.mindfulness.willow'),original)
  }finally {
    if(windowBefore===undefined) delete globalThis.window
    else globalThis.window=windowBefore
    if(storage) Object.defineProperty(globalThis,'localStorage',storage)
    else delete globalThis.localStorage
  }
  const page=d.screen('game',c.id)
  assert(page.rows.some(r=>r.label.startsWith('Willow Journey')))
  assert(page.rows.some(r=>r.label==='Willow Calendar'))
  d.choose('Willow Calendar',false)
  assert.equal(d.choose('Export save',false).title,'Mouse or keyboard required')
  d.screen('game',c.id)
  d.choose('Willow Calendar')
  d.choose('Export save')
  d.choose('Export…')
  d.act('confirm')
  assert.equal(d.act('publish').effect.files,1)
  assert.deepEqual(open(d.state.members[0]).entries.map(e=>e.slot),[4])
  const page2=d.screen('backup')
  assert.match(page2.detail,/mindfulness activities and dates/)
  d.choose('Create backup')
  d.act('confirm')
  const set=d.act('publish').effect
  assert.equal(set.files,2)
  assert.deepEqual(open(d.state.members[0]).entries.map(e=>e.slot),[1,4])

  // An independent calendar remains eligible after removing the journey.
  d.screen('game',c.id)
  d.choose('Willow Journey')
  d.choose('Delete save')
  d.act('confirm')
  d.screen('backup')
  assert.match(d.choose('Create backup').effect.reason,/mindfulness activities and dates/)
  d.act('cancel')
  assert.deepEqual(open(d.state.members[0]).entries.map(e=>e.slot),[1,4])
  d.choose('Create backup')
  d.act('confirm')
  assert.equal(d.act('publish').effect.files,1)
  assert.deepEqual(open(d.state.members[0]).entries.map(e=>e.slot),[4])
})

function shape(v) {
  if (Array.isArray(v)) return {type:'array',maxItems:64,items:shape(v[0]??'')}
  if (v===null) return {type:'null'}
  if (typeof v==='string') return {type:'string',maxLength:4096}
  if (typeof v!=='object') return {type:typeof v}
  return {type:'object',required:Object.keys(v),additionalProperties:false,
    properties:Object.fromEntries(Object.entries(v).map(([k,item])=>[k,shape(item)]))}
}
function recoverySet(c,entries) {
  const d=harness(),{send}=d.begin(c)
  const groups=send({method:'groups'}).value
  const copies=groups.map(keys=>keys.map(()=>null))
  const values=groups.map(()=>null)
  for (const [slot,index,payload] of entries) {
    copies[slot-1][index]=canonical(payload)
    values[slot-1]={index,label:'Sample',payload}
  }
  function read(method) {
    send({method:'probe',values:copies})
    return send({method,values})
  }
  function checkClean() {
    assert.deepEqual(read('inventory'),{value:true})
    assert.equal(d.state.data.size,0)
    assert.deepEqual(read('adopt'),{value:true,imported:entries.length})
    for (const [slot,,payload] of entries)
      assert.equal(canonical(send({method:'read',slot}).value.entry.payload),canonical(payload))
  }
  return {checkClean,read,copies,values}
}
test('S06 clean campaigns, journeys, calendars and cassettes import without a desktop prompt',()=>{
  const party={name:'Fern',reached:['home'],node:'home',cleared:[],bars:[],party:[],lamps:{},club:{cards:{}},xp:3}
  const split={...campaign,id:'games.splitstone',rules:JSON.stringify(shape(party))}
  const campaigns=recoverySet(split,[[1,0,party]])
  campaigns.copies[0][1]=canonical({...party,xp:2})
  campaigns.checkClean()
  const cassette={story:{mode:'walk',part:0,pos:{local:0},age:0,t:1,chapterT:0,roomT:0,modeT:0,
    tapCount:4,taps:[],history:{knocks:[],traces:[]},draftKeys:[],draft:[],echoPlan:[],echoCount:0,
    selected:-1,heardMoments:[],sequenceTime:-1},first:null}
  const sustain={...single,id:'games.sustain',rules:JSON.stringify(shape(cassette))}
  recoverySet(sustain,[[1,0,cassette]]).checkClean()
  recoverySet(lanternFiles(),[[1,0,visitFile],[4,0,dayFile]]).checkClean()
})
test('S06 damaged companions require review and a changed backup or proposal invalidates a clean read',()=>{
  const files=()=>recoverySet(lanternFiles(),[[1,1,visitFile]])
  const fallback=files()
  fallback.copies[0][0]='?'
  const review=fallback.read('inventory')
  assert.equal(review.ask,'adopt')
  assert.match(review.reason,/some copies of Willow Journey/)
  assert.match(review.reason,/Backup/)
  assert.doesNotMatch(review.reason,/cannot use that slot/)
  for (const change of [f=>{f.copies[0][2]='{}'},f=>{f.values[0].label='New name'}]) {
    const f=files()
    assert.deepEqual(f.read('inventory'),{value:true})
    change(f)
    assert.throws(()=>f.read('adopt'),{code:'STALE'})
  }
})

test('S06/S15 reviewed club recovery sets, ownership, retired credits and frozen room layout',()=>{
  // Deliberately small structural fixture. The real cartridge additionally
  // enumerates all 100 valid layout keys and each club collectible.
  const mark={date:'2026-12-26',instant:0}
  const room={done:null,started:true,elapsed:124,turns:2,marks:0,keys:0,failures:0,split:0,items:0,warps:0,
    ball:{x:50,y:50,vx:0,vy:1,spin:0,angle:0,skin:1},weights:[],ring:[],
    map:{w:26,h:13,tiles:[],devices:[],hazards:[],items:[]}}
  const pause={id:'main.sky',version:1,model:canonical(room)}
  const run={campaign:'core.main',room:pause.id,layout:'0/main.sky/1/26/13/0/0/0/0',
    owner:'player1',index:0,runID:'visit2',cleared:[],snapshot:pause,checkpoint:null}
  const row=(key,value)=>({key,value})
  const person={id:'player1',slot:0,name:'Alex',earned:[],shirts:[],party:{shirts:[],wins:[]},
    arcade:[],trips:[row('core.main',{run,practice:[],bests:[]})]}
  const payload={serial:7,players:[person],history:[],cabinet:[],
    boards:[row('core.case',[row('case.sky',{first:mark,people:[row('player1',mark)]})])],
    results:[row('party.v1',{key:'party.v1',title:'Match',rows:[
      {name:'Alex',slot:0,id:null,retired:'player3'}]})],
    rack:{hints:[],pair:[34,38],order:'regulation cherry away custard grounds grape bubblegum tangerine mint walnut nickel midnight'
      .split(' ').map(k=>'club.'+k)}}
  const c={...shared,id:'games.soccer-breaker',rules:JSON.stringify(shape(payload))}
  const club=recoverySet(c,[[1,1,payload]])
  club.copies[0][0]='{"format":1}'
  club.checkClean()
  const probe=(first,other)=>validator.probe(c,[[first,other]])
  const book={index:1,label:'Club',payload}
  assert.deepEqual(validator.groups(c),[['games.soccer-breaker.book.0','games.soccer-breaker.book.1']])
  assert.equal(validator.inventory(c,[book],probe('?','{"format":1}'))[0].source,'Book 2')
  assert.equal(validator.inventory(c,[null],probe('{"format":2}','{"format":1}'))[0].status,'unsupported')
  assert.match(validator.validate(c,payload),/1\/12 players/)
  for (const mutate of [
    b=>b.players[0].trips[0].value.run.owner='player3',
    b=>b.players[0].trips[0].value.run.index++,
    b=>b.players[0].trips[0].value.run.snapshot.version++,
    b=>b.players[0].trips[0].value.run.snapshot.model=canonical({...room,ball:{...room.ball,x:-5}}),
    b=>b.boards[0].value[0].value.people[0].key='player3',
    b=>b.boards[0].value[0].value.first.date='2025-02-29',
    b=>b.results[0].value.rows[0].retired='player1',
    b=>b.results.push(b.results[0])
  ]) {
    const bad=JSON.parse(JSON.stringify(payload))
    mutate(bad)
    assert.throws(()=>validator.validate(c,bad))
  }
  assert.deepEqual(validator.probe({...c,id:'games.splitstone',slots:6,model:'independent'},
    Array.from({length:6},()=>['{"curve":3}','{"version":2}']))[0].states,['unsupported','ok'])
  assert.deepEqual(validator.probe({...c,id:'games.sustain',model:'independent'},
    [['{"version":2}','{"version":3}']])[0].states,['ok','unsupported'])
})

// The same unrelated package exercises both hosts. It never supplies a
// game ID, a storage origin or an instruction to write in its proposal.
const oldScore = {slot:1,keys:['run','run.good'],maxBytes:256,versions:{version:2}}
const declared = (slots=[oldScore],c=single) => ({...c,migration:JSON.stringify({version:1,slots})})
const oldFile = score => JSON.stringify({version:2,score})
function decodeScore({copies,propose}) {
  const index = copies.findIndex(x => x !== null)
  const value = {index,label:'Sky',payload:{score:JSON.parse(copies[index]).score}}
  propose(value)
  value.payload.score = 999
}
function documentGame(d,c,values) {
  const prompts=[], reads=[]
  const snapshot=()=>d.run({op:'snapshot',id:c.id})
  async function launch({answer=true,decode=decodeScore,afterReview,play,drop}={}) {
    const {session,call}=d.begin(c)
    const before=Object.getOwnPropertyDescriptors(globalThis)
    const window=new EventTarget()
    const storage={getItem(key) {
      reads.push(key)
      if (values.get(key) instanceof Error) throw values.get(key)
      return values.get(key) ?? null
    }}
    for (const [key,value] of Object.entries({window,localStorage:storage,Storage:undefined}))
      Object.defineProperty(globalThis,key,{value,configurable:true})
    if (decode) window.addEventListener('teleos:saves-legacy-v1',event=>decode(event.detail))
    try {
      const {api}=source('SaveBridge')({id:c.id,saves:{session,capacity:c.slots,schema:c.schema,model:c.model}},
        async text=>{
          try {
            let result=call('message',{text})
            if (result.ask) {
              prompts.push(result)
              result=answer ? call('message',{text,confirmed:true}) : call('cancel',{legacy:result.ask==='adopt'})
              afterReview?.()
            }
            if (drop && JSON.parse(text).request.method==='adopt') throw Error('Lost reply')
            return JSON.stringify(result)
          } catch (e) {return JSON.stringify({error:e.code||'IO'})}
        },()=>false)
      const rows=await api.list()
      return play ? await play(api,rows) : rows
    } finally {
      call('end')
      for (const key of ['window','localStorage','Storage']) {
        if (before[key]) Object.defineProperty(globalThis,key,before[key])
        else delete globalThis[key]
      }
    }
  }
  return {launch,prompts,reads,snapshot}
}

test('S06 generic declaration is bounded, literal, unique and tied to declared slots',()=>{
  for (const invalid of [
    {keys:[]},{keys:['a','b','c','d','e']},{keys:['k','k']},{labels:['One']},{labels:['OK','\nBad']},{receipt:'run'},{receipt:null},
    {keys:['teleos://other/']},{keys:['../file']},{keys:['*']},{keys:['a'.repeat(129)]},
    {slot:0},{slot:2},{maxBytes:0},{maxBytes:8388609},{versions:{}},{versions:{v:-1}},
    {versions:{v:1.1}},{wrapped:'a.b'},{origin:'other'},{versions:{v:1,a:2,b:3,c:4,d:5}}
  ]) assert.throws(()=>validator.contract(declared([{...oldScore,...invalid}])))
  const two={...single,slots:2}
  for (const row of [{...oldScore,slot:2},{...oldScore,keys:['different']},
    {...oldScore,slot:2,keys:['different'],receipt:'run'}])
    assert.throws(()=>validator.contract(declared([oldScore,row],two)))
  for (const migration of ['{}',' '.repeat(32769),declared().migration.replace('"version":1','"version":1,"version":1'),
    declared().migration.replace('"version":1','"version":2')])
    assert.throws(()=>validator.contract({...single,migration}))
  const c=declared([{...oldScore,slot:2,wrapped:'data'}],two)
  assert.deepEqual(validator.groups(c),[[],oldScore.keys])
  const probe=raw=>validator.probe(c,[[],[raw,oldFile(1)]])[1].states[0]
  assert.equal(probe('{"data":"{\\"version\\":3}"}'),'unsupported')
  assert.equal(probe('{"version":3,"data":"{}"}'),'unsupported')
  assert.equal(probe('{"version":1,"version":2}'),'damaged')
  assert.equal(probe(JSON.stringify({text:'é'.repeat(128)})),'damaged')
})

test('S06 clean declared migration is reviewed, detached, cancelable and exact on both passes',async()=>{
  const d=harness(),c=declared(),first=oldFile(9)
  const data=new Map([['run',first],['unrelated','private']])
  const game=documentGame(d,c,data)
  await assert.rejects(game.launch({answer:false}),{code:'LEGACY'})
  assert.equal(game.snapshot(),null)
  assert.match(game.prompts[0].reason,/run \(Primary\) → File 1 · Sky · Save Data/)
  assert.deepEqual(game.reads,['run','run.good','run','run.good'])
  await assert.rejects(game.launch({decode:null}),{code:'UNSUPPORTED'})
  await assert.rejects(game.launch({decode:detail=>{
    decodeScore(detail)
    try { decodeScore(detail) } catch {}
  }}),{code:'INVALID'})
  await assert.rejects(game.launch({decode:detail=>{
    decodeScore(detail)
    data.set('run.good',oldFile(7))
  }}),{code:'STALE'})
  data.delete('run.good')
  await assert.rejects(game.launch({afterReview:()=>data.set('run.good',oldFile(6))}),{code:'STALE'})
  data.delete('run.good')
  let pass=0
  await assert.rejects(game.launch({decode:({propose})=>propose({index:0,label:'Try '+(++pass),payload:{score:9}})}),
    {code:'STALE'})
  assert.equal(game.snapshot(),null)
  data.set('run.good',new Error('Read failed'))
  await assert.rejects(game.launch(),{code:'IO'})
  data.delete('run.good')
  const score=await game.launch({play:async api=>(await api.read(1)).entry.payload.score})
  assert.equal(score,9)
  assert.deepEqual([...data],[['run',first],['unrelated','private']])
  assert.deepEqual([...new Set(game.reads)],oldScore.keys)
})

test('S06 fallback, sparse slots, future versions, decoder reports and closed payloads',async()=>{
  const slots=[1,3,4,5,6].map(slot=>({...oldScore,slot,keys:['a'+slot,'b'+slot]}))
  const c=declared(slots,{...single,slots:6,schema:2})
  const data=new Map([['a1','x'.repeat(257)],['b1',oldFile(2)],['a3',oldFile(3)],['b3','{"version":4}'],
    ['a4','{}'],['a5','{}'],['a6','{}']])
  const game=documentGame(harness(),c,data)
  const seen=[]
  const rows=await game.launch({decode:detail=>{
    const {slot,propose,copies,states}=detail
    seen.push(slot)
    if (slot===1) {
      assert.ok([detail,copies,states].every(Object.isFrozen))
      assert.deepEqual(copies,[null,oldFile(2)])
      assert.deepEqual(states,['damaged','ok'])
      decodeScore(detail)
    } else if (slot===6) propose({index:0,label:'Bad',payload:{score:-1}})
    else propose({status:slot===4?'damaged':'unsupported'})
  }})
  assert.deepEqual(rows.map(r=>r.status),['ready','empty','unsupported','damaged','unsupported','damaged'])
  assert.deepEqual(seen,[1,4,5,6,1,4,5,6])
  assert.match(game.prompts[0].reason,/b1 \(Backup 1\) → File 1/)
  assert.match(game.prompts[0].reason,/File 3.*unsupported/)
  assert.equal(game.reads.includes('a2'),false)
})

test('S06 interrupted adoption, lost reply, retirement, changed originals and return to an earlier source',async()=>{
  const c=declared(),d=harness({failWrite:2}),data=new Map([['run',oldFile(4)]])
  const a=documentGame(d,c,data)
  await assert.rejects(a.launch(),{code:'IO'})
  assert.equal(d.state.data.size,0)
  await assert.rejects(a.launch({drop:true}),{code:'IO'})
  const saved=a.snapshot()
  assert.equal(saved.slots[0].status,'ready')
  await a.launch()
  assert.deepEqual(a.snapshot(),saved)
  assert.equal(a.prompts.length,2)
  data.set('run',oldFile(5))
  await assert.rejects(a.launch({answer:false}),{code:'CANCELLED'})
  assert.deepEqual(a.snapshot(),saved)
  await a.launch()
  assert.match(a.prompts.at(-1).reason,/pinned History, current save stays active/)
  const extra=a.snapshot()
  assert.equal(extra.history.length,1)
  assert.equal(extra.history[0].pinned,true)
  assert.deepEqual(extra.slots,saved.slots)
  await a.launch({play:(api,[{slot,token}])=>api.erase({slot,token})})
  const erased=a.snapshot()
  assert.equal(erased.slots[0].status,'empty')
  data.delete('run')
  await a.launch()
  assert.match(a.prompts.at(-1).reason,/original removed/)
  const reviewed=a.prompts.length
  for (const score of [4,5,4]) { data.set('run',oldFile(score)); await a.launch() }
  assert.equal(a.prompts.length,reviewed)
  assert.deepEqual(a.snapshot().history,erased.history)
  assert.deepEqual(a.snapshot().slots,erased.slots)
  const second=documentGame(d,{...c,source:'other'},data)
  await second.launch()
  assert.match(second.prompts[0].reason,/trust this replacement game/)
  assert.equal(a.snapshot().history.length,erased.history.length+1)
  assert.equal(a.snapshot().slots[0].status,'empty')
  await a.launch()
  assert.equal(a.prompts.at(-1).info.sourceChanged,true)
  assert.equal(a.snapshot().history.length,erased.history.length+1)
  data.set('run',oldFile(6))
  await a.launch()
  assert.equal(a.snapshot().history.length,erased.history.length+2)
  assert.equal(a.snapshot().slots[0].status,'empty')
})

test('S06 an existing managed game keeps its active file and can report its own receipts',async()=>{
  const d=harness(),existing=d.start(single)
  const [{token}]=existing.send({method:'list'}).value
  existing.send({method:'write',slot:1,token,label:'Current',payload:{score:7}})
  existing.call('end')
  const c=declared([{...oldScore,receipt:'mark'}])
  const data=new Map([['run',oldFile(1)],['mark','adopted']])
  const game=documentGame(d,c,data)
  const original=game.snapshot()
  const decode=detail=>detail.receipt ? detail.propose({status:detail.receipt}) : decodeScore(detail)
  await game.launch({decode})
  assert.equal(game.prompts.length,0)
  assert.deepEqual(game.snapshot().slots,original.slots)
  assert.equal(game.snapshot().history.length,0)
  data.delete('mark')
  await game.launch({decode})
  assert.equal(game.prompts.length,0)
  data.set('run',oldFile(2))
  await assert.rejects(game.launch({decode,afterReview:()=>data.set('mark','deleted')}),{code:'STALE'})
  assert.equal(game.snapshot().history.length,0)
  await game.launch({decode})
  data.delete('mark')
  await game.launch({decode})
  assert.deepEqual(game.snapshot().slots,original.slots)
  assert.equal(game.snapshot().history.length,0)
  data.set('run',oldFile(3))
  await game.launch({decode})
  assert.equal(game.snapshot().history.length,1)
  assert.deepEqual(game.snapshot().slots,original.slots)
  data.set('mark','x'.repeat(4097))
  await assert.rejects(game.launch({decode}),{code:'INVALID'})
  data.delete('mark')
  await assert.rejects(game.launch({decode:({propose})=>propose({status:'deleted'})}),{code:'INVALID'})
  const missing=documentGame(harness(),c,data)
  data.set('mark','adopted')
  await assert.rejects(missing.launch({decode,answer:false}),{code:'CANCELLED'})
  assert.equal((await missing.launch({decode}))[0].status,'unsupported')
})

test('S06 a prior positional receipt upgrades once, even after an intentional deletion',async()=>{
  const d=harness(),c=lanternFiles(),raw=oldFile(3),link=d.begin(c)
  const groups=validator.groups(c)
  const copies=groups.map(keys=>keys.map(()=>null)),results=groups.map(()=>null)
  copies[0][0]=raw
  results[0]={index:0,label:'Sky',payload:visitFile}
  for (const method of ['inventory','adopt']) {
    link.send({method:'probe',values:copies})
    link.send({method,values:results})
  }
  const [{token}]=link.send({method:'list'}).value
  link.send({method:'erase',slot:1,token},true)
  link.call('end')
  // Recreate the shipped catalog shape and checksum, without new fields.
  const key=codec.hash(['catalog',1,c.id])
  const before=parse(d.state.data.get(key)).data
  delete before.adoptions
  for (const row of before.ledger) delete row.scope
  d.state.data.set(key,canonical({data:before,checksum:codec.hash(before)}))
  const next=declared(groups.map((keys,i)=>({...oldScore,slot:i+1,keys})),c)
  const game=documentGame(d,next,new Map([[groups[0][0],raw]]))
  for (let i=0;i<2;i++) await game.launch({decode:({propose})=>propose(results[0])})
  assert.equal(game.prompts.length,0)
  assert.equal(game.snapshot().slots[0].status,'empty')
  assert.equal(game.snapshot().history.length,1)
})

test('S06 approval must refer to the same proposal and a fresh second probe',()=>{
  const c=declared(),d=harness(),{send}=d.begin(c),copies=[[oldFile(2),null]]
  const values=[{label:'Two',index:0,payload:{score:2}}]
  send({method:'probe',values:copies})
  assert.equal(send({method:'inventory',values}).ask,'adopt')
  assert.throws(()=>send({method:'inventory',values:[{...values[0],label:'Other'}]},true),{code:'STALE'})
  send({method:'inventory',values},true)
  assert.throws(()=>send({method:'adopt',values}))
  assert.equal(d.state.data.size,0)
})

test('S06 replacement of a reviewed cartridge aborts before the first write',async()=>{
  let current=true
  const d=harness({currentSource:()=>current}),game=documentGame(d,declared(),new Map([['run',oldFile(5)]]))
  await assert.rejects(game.launch({afterReview:()=>{current=false}}),{code:'STALE'})
  assert.equal(d.state.data.size,0)
})

test('S06 large reviews fit native dialogs and show every source before consent',async()=>{
  const slots=Array.from({length:32},(_,i)=>({...oldScore,slot:i+1,keys:['save.'+i+'.'+'x'.repeat(112)]}))
  const c=declared(slots,{...single,slots:32})
  const game=documentGame(harness(),c,new Map(slots.map(({keys,slot})=>[keys[0],oldFile(slot)])))
  await assert.rejects(game.launch({answer:false}),{code:'LEGACY'})
  assert.equal(game.snapshot(),null)
  const {pages,info}=game.prompts[0]
  assert.ok(pages.length>1)
  assert.equal(info.sources.length,32)
  assert.deepEqual(pages.flatMap(p=>p.reason.split('\n').filter(line=>line.includes(' → '))),info.sources)
  for (const [i,page] of pages.entries()) {
    assert.ok(page.reason.length <= 640)
    assert.match(page.title,new RegExp((i+1)+' of '+pages.length))
    assert.equal(page.accept,i===pages.length-1?'Continue':'Next')
  }
})
