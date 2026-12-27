'use strict'

// The same navigation tree drives AppKit and Electron. Callbacks stay here
// in the trusted host. A view receives only inert text and row numbers.
function saveDesk(host, codec, validator, planner, db, busy) {
  const archive = (typeof require === 'function' ? require('./SaveArchive.js') : saveArchive)(host,codec,db)
  const { check, hash } = codec
  const size = n => {
    if (!Number.isSafeInteger(n)) return 'Unavailable'
    if (n < 1024) return n + ' B'
    for (const [scale,unit] of [[2**30,'GB'],[2**20,'MB'],[1024,'KB']]) {
      if (n >= scale) return (n / scale).toFixed(n >= 100 * scale ? 0 : 1) + ' ' + unit
    }
  }
  const exact = n => Number.isSafeInteger(n) ? n.toLocaleString('en-US') + ' bytes' : 'Size unavailable'
  const date = iso => iso ? iso.slice(0,16).replace('T',' ') + ' UTC' : 'Time unknown'
  const file = (g,n) => validator.slotName(g,n) || 'File ' + String(n).padStart(2,'0')
  const quantity = (n,noun) => n + ' ' + noun + (n === 1 ? '' : 's')
  const label = (r,g) => g.shared ? 'Entire scorebook' : validator.slotName(g,r.slot) || r.label || file(g,r.slot)
  const message = (title,detail) => ({ title,detail,rows:[] })
  const names = {all:'All Saves',history:'Save History',storage:'Storage Management',
    export:'Export Selected',backup:'Back Up All Saves',removed:'Uninstalled Games',
    gallery:'Gallery',import:'Import Saves',game:'Save Data'}
  const options = { add:'Add save', advance:'Update existing save', incoming:'Use incoming',
    copy:'Keep both as separate files', archive:'Archive incoming', switch:'Switch entire scorebook' }
  let stack = [], view, actions, current, env, pending, stage, confirmed, selection
  const here = () => stack.at(-1)
  const child = (kind,extra = {}) => { stack.push({kind,focus:0,...extra}); return draw() }
  const previous = () => {
    const old = stack.pop()
    if (old?.kind === 'groups') stage = null
    if (!stack.length) return { exit:true }
    return draw()
  }
  function page(title,detail) { view = message(title,detail); actions = [] }
  function row(label,detail,value,onSelect,extra = {}) {
    view.rows.push({ label,detail:detail || '',value:value || '', readOnly:!onSelect, ...extra })
    actions.push(onSelect || (()=>draw()))
  }
  function desktop(label,detail,callback,danger = false) {
    row(label,detail,'',callback,{desktop:true,danger})
  }
  const notice = (title,detail) => child('notice',{title,detail})
  function effect(type, data = {}) {
    const nonce = host.uuid()
    pending = { type,nonce, ...data }
    return { ...view, effect:{ type,nonce,...data } }
  }
  function ask(title,reason,accept,execute) {
    check(current.desktop,'CANCELLED')
    confirmed = execute
    return effect('ask',{title,reason,accept})
  }
  function library() {
    const games = new Map()
    for (const g of env.games) {
      if (games.has(g.id)) { games.get(g.id).ambiguous = true; continue }
      games.set(g.id,{...g,installed:true})
    }
    for (const id of db.games()) {
      if (!games.has(id)) games.set(id,{id,installed:false})
    }
    return [...games.values()].map(g => {
      const s = db.snapshot(g.id)
      const title = g.title || s?.title || 'Unavailable game'
      const active = s?.slots.filter(r=>r.record) || []
      const history = s?.history.length || 0
      const bytes = (s?.activeBytes || 0) + (s?.historyBytes || 0)
      const shared = (s?.model || g.c?.model) === 'shared'
      const running = busy(g.id) || g.busy
      let reason = null, status = 'Managed'
      if (g.ambiguous || g.unavailable) { reason='unavailable'; status='Check installation' }
      else if (running) { reason='busy'; status='Close game first' }
      else if (!s) {
        reason = g.c ? 'unavailable' : 'game-managed'
        status = g.c ? 'Launch once to check old files' : 'Game-managed'
      } else if (s.warning) { reason='unavailable'; status='Check final save' }
      else if (g.installed) {
        try { check(g.c); db.ready(g.c,s.generation) }
        catch { reason='unsupported'; status='Check game version' }
      } else status='Uninstalled'
      const capacity = s?.capacity || g.c?.slots || 0
      const count = validator.slotName(g,1) ?
        active.filter(s=>s.slot<=3).length+'/3 journeys · '+active.filter(s=>s.slot>3).length+'/3 calendars' :
        shared && active.length ? '1 scorebook · ' + active[0].record.summary :
        active.length + '/' + capacity + (capacity === 1 ? ' file' : ' files')
      const last = active.map(r=>r.record.savedAt).filter(Boolean).sort().at(-1)
      return {...g,title,s,active,bytes,history,shared,reason,status,running,count,last}
    })
  }
  function lookup(id) {
    const game = library().find(g=>g.id === id)
    check(game,'STALE')
    return game
  }
  function permitted(g) {
    check(g.installed && g.c && !g.running && !g.ambiguous && !g.unavailable && g.s,'BUSY')
    return g.c
  }
  const chooser = (g,kind='game') => () => child(kind,{id:g.id})
  function listing(p,games) {
    const history = p.kind === 'history', storage = p.kind === 'storage'
    const exporting = p.kind === 'export', removed = p.kind === 'removed'
    const sorted = games.filter(g => removed ? !g.installed : history ? g.history : true)
    const order = p.sort || 0
    sorted.sort((a,b)=> (order === 1 ? (b.lastPlayed || 0) - (a.lastPlayed || 0) : order === 2 ?
      (storage ? (b.size||0) - (a.size||0) : b.bytes - a.bytes) : 0) || a.title.localeCompare(b.title))
    const total = key => games.reduce((n,g)=>n+(g.s?.[key] || 0),0)
    page(names[p.kind],storage ?
      size(host.free()) + ' free · Active ' + size(total('activeBytes')) + ' · History ' + size(total('historyBytes')) +
        ' including ' + size(total('pinnedBytes')) + ' pinned' :
      history ? 'Inactive versions. Each save keeps ten unpinned versions plus its pins.' :
      removed ? 'Stored here until you return. Export still works. Reinstall to play.' :
      exporting ? 'Select files or whole scorebooks. Review your selection before sharing.' :
      'Current local profile · Select a game to view its files and storage.')
    if (exporting) {
      const count = selection.size
      row('Review selection',count ? 'Check the files and titles before exporting.' : 'Choose files below.',String(count),
        () => count ? child('reviewExport') : draw())
    }
    if (storage) row('Gallery',photoSummary(),size(photoBytes()),()=>child('gallery'),{icon:'photos'})
    if (sorted.length > 1) row('Sort by','Select to change order.',['Title','Last played','Size'][order],
      ()=>{ p.sort = (order+1)%3; return draw() })
    if (!sorted.length) row(history ? 'No versions yet' : 'No games here','Back to Save Data','',previous)
    for (const g of sorted) {
      const details = history ? quantity(g.history,'version') + ' · ' + size(g.s.historyBytes) :
        storage ? (g.installed ? g.origin || 'Installed game' : 'Uninstalled') + ' · Saves ' + size(g.bytes) :
        (g.s ? g.count + ' · ' + (g.active.length ? date(g.last) + ' · ' : '') : '') + g.status
      row(g.title,details, storage ? (g.installed ? size(g.size) : '—') :
        history ? size(g.s.pinnedBytes) + ' pinned' : g.s ? size(g.bytes) : '',
        chooser(g,history ? 'versions' : exporting ? 'pick' : 'game'),{game:g.id})
    }
  }
  function gamePage(g) {
    const { s } = g
    page(g.title, g.status + (s ? ' · ' + g.count + ' · ' + size(g.bytes) : ''))
    const played = g.playedOn ? 'Last played ' + g.playedOn : 'Not played yet'
    row(g.installed ? g.origin || 'Installed game' : 'Game uninstalled',g.installed ?
      played + (g.version ? ' · v' + g.version : '') : 'Reinstall this title to play these saves.',
      g.installed ? size(g.size) : '',null,{icon:'game'})
    if (g.running) {
      row('Resume to save','Transfers require a closed game. Use Home to resume or close it.','')
    }
    if (!s) {
      row(g.c ? 'No managed catalog yet' : 'This game manages its own saves',
        g.c ? 'Launch the game once to check for legacy progress.' : 'Save sizes and contents are private to the game.')
      return
    }
    if (s.warning && !g.running && g.c) {
      desktop('Check last successful save','The final checkpoint did not finish. Verify your files before transferring.',
        ()=>manage(g,{action:'acknowledge'},'Use last successful save?',
          'Recent progress may be missing. This clears the warning and allows transfers of the last confirmed files.'))
    }
    row('Active saves',exact(s.activeBytes) + ' · ' + g.status,size(s.activeBytes))
    row('Save History',quantity(s.history.length,'version') + ' · ' + size(s.pinnedBytes) + ' pinned',size(s.historyBytes),
      chooser(g,'versions'),{icon:'history'})
    for (const slot of s.slots) {
      const r=slot.record
      const title = g.shared ? 'Scorebook' : file(g,slot.slot)
      const note = slot.slot > s.capacity ? 'Outside current capacity' :
        slot.status === 'empty' ? 'Empty' : slot.status === 'ready' ? '' : 'Protected · ' + slot.status
      row(title + (r && r.label && validator.slotKind(g,r.slot)!=='calendar' ? ' · ' + r.label : ''),note || r.summary,r ? size(r.size) : '',
        r ? ()=>child('record',{id:g.id,slot:slot.slot}) : null)
    }
    if (g.active.length && !g.reason) row('Export Selected','Choose files from this game.','',chooser(g,'pick'))
    if (g.installed && !g.reason) row('Import Saves','Review a package for this title.','',()=>child('import',{id:g.id}))
  }
  function versions(g) {
    page('Save History',g.title + ' · Inactive versions · ' + exact(g.s.historyBytes) +
      ' including ' + size(g.s.pinnedBytes) + ' pinned')
    if (!g.history) row('No versions yet','Incoming updates keep your previous progress here.','',previous)
    for (const h of g.s.history) {
      const r=h.record
      row((h.pinned?'Pinned · ':'')+label(r,g),h.reasons.at(-1)+' · '+date(r.savedAt),size(r.size),
        ()=>child('record',{id:g.id,key:r.revisionId}))
    }
  }
  function recordPage(g,p) {
    const history = g.s.history.find(v=>v.record.revisionId===p.key)
    const r = history?.record || g.s.slots[p.slot-1]?.record
    check(r,'STALE')
    const target = g.s.slots.find(s=>s.record?.saveId===r.saveId)
    const empty = g.s.slots.filter(s=>s.status==='empty' && s.slot<=g.s.capacity &&
      validator.slotKind(g,s.slot) === validator.slotKind(g,r.slot))
    const title=label(r,g)
    page(title,(history ? 'Inactive · ' : 'Active · ') + g.title + ' · ' + exact(r.size))
    row(history ? 'Saved version' : g.shared ? 'Whole scorebook' : file(g,r.slot),r.summary,size(r.size))
    row('Last saved',date(r.savedAt),r.gameVersion ? 'Game v'+r.gameVersion : 'Version unknown',null,{icon:'history'})
    row('Save format','API 1 · Exchange 2 · Payload schema '+r.schema,'',null,{icon:'info'})
    row('Storage',exact(r.payloadBytes)+' game data · '+exact(r.size)+' with metadata','',null,{icon:'storage'})
    if (history) {
      row('Saved to History',history.reasons.join(' · '),history.pinned?'Pinned':'')
      const active = target?.record || (g.shared ? g.active[0]?.record : null)
      if (active) row('Currently in play',active.summary,date(active.savedAt))
    }
    if (g.shared) {
      row('Players stay together','A transfer includes every player, linked record and shared unlock.')
      for (const text of r.players) row(text,'Read-only player summary')
    }
    if (g.reason) {
      row(g.status,'Reopen this page after resolving the issue.')
      return
    }
    desktop(history?'Export version':'Export save','Plaintext copy · No other files included',()=>{
      selection.clear()
      select(g,r,history?.record.revisionId || r.slot)
      return child('reviewExport')
    })
    if (!g.installed) return
    if (!history) {
      desktop('Pin a snapshot','Keep a copy outside normal history cleanup.',
        ()=>manage(g,{action:'snapshot',slot:r.slot,pin:true},'Pin this version?',r.summary))
      desktop('Delete save','Remove from play and keep a recovery copy in History.',()=>
        manage(g,{action:'erase',slot:r.slot},'Delete '+title+'?',
          (g.shared ? 'All players will leave play. ' : file(g,r.slot)+' will become empty. ') +
          'The current version moves to Save History.'),true)
      return
    }
    const key=p.key
    const restore = (action,slot) => manage(g,{action,key,slot},g.shared?'Switch the entire scorebook?' :
      action === 'copy' ? 'Create a separate copy?' : 'Restore '+file(g,slot)+'?',
      r.summary+'. '+ (g.s.slots[slot-1].record ?
        'Replace active progress and keep it in History. ' : 'Use an empty file. ') +
        (g.shared ? 'All players switch together. Local settings stay here.' : ''))
    if (g.shared && ['ready','empty'].includes(g.s.slots[0].status)) {
      desktop('Switch scorebook','Replace the entire active book. Keep it in History.',()=>restore('switch',1),true)
    } else if (!g.shared) {
      if (target && target.slot <= g.s.capacity) desktop('Restore '+file(g,target.slot),
        'Keep the current version in History.',()=>restore('restore',target.slot),true)
      for (const s of empty) desktop((target?'Restore as copy · ':'Restore to ')+file(g,s.slot),
        target?'Creates a new save identity.':'Recover to an empty file. Deleted saves get a new identity.',
        ()=>restore(target?'copy':'restore',s.slot))
    }
    desktop(history.pinned?'Unpin version':'Pin version','Keep the newest ten unpinned versions per save.',
      ()=>manage(g,{action:history.pinned?'unpin':'pin',key},history.pinned?'Unpin this version?':'Pin this version?',
        history.pinned?'This version will count toward cleanup.':'This version stays until you unpin it.'))
    if (!history.pinned) desktop('Delete version','Permanent. Active progress will stay in place.',
      ()=>manage(g,{action:'remove',key},'Delete this version permanently?',
        'This cannot be undone. Consider exporting a copy first.'),true)
  }
  function expiry(n) {
    return n ? ' ' + quantity(n,'older unpinned version') + ' will expire. Cancel to pin or export first.' : ''
  }
  function manage(g,command,title,warning) {
    const c=permitted(g), generation=g.s.generation
    const b=db.ready(c,generation,command.action==='acknowledge')
    const item=b.slots[command.slot-1]
    const outgoing=item?.record ? [{record:item.record,pinned:command.pin}] : []
    const count=db.expiring(b,outgoing,command.action==='unpin'?command.key:null)
    return ask(title,warning + expiry(count),'Continue',()=>{
      const fresh=permitted(lookup(g.id))
      check(hash(c)===hash(fresh),'STALE')
      db.manage(fresh,{ ...command,generation },true)
      if (here().kind==='record') stack.pop()
      return { ...draw(), cleanup:g.id, refresh:true }
    })
  }

  function select(g,r,key) {
    const id=g.id + '/' + key
    if (selection.has(id)) selection.delete(id)
    else selection.set(id,{ id:g.id, title:g.title, generation:g.s.generation, key,
      label:label(r,g), calendar:validator.slotKind(g,r.slot)==='calendar', summary:r.summary, bytes:r.size })
  }
  function pick(g) {
    page('Export Selected',g.title + ' · '+g.status)
    if (g.reason || !g.active.length) {
      row(g.reason ? g.status : 'No active saves','No files available to export.','',previous)
      return
    }
    row('Review selection','Includes files selected across titles.',String(selection.size),
      ()=> selection.size ? child('reviewExport') : draw())
    for (const {record:r} of g.active) {
      row(g.shared?'Whole scorebook':validator.slotName(g,r.slot) || file(g,r.slot)+' · '+label(r,g),r.summary,
        selection.has(g.id+'/'+r.slot)?'Selected':size(r.size),()=>{select(g,r,r.slot); return draw()})
    }
  }
  function backup(games) {
    const excluded=[]
    selection.clear()
    for (const g of games) {
      if (g.reason) { excluded.push({cartridgeId:g.id,reason:g.reason}); continue }
      for (const s of g.s.slots) {
        if (s.record) select(g,s.record,s.slot)
        else if (s.status!=='empty') excluded.push({cartridgeId:g.id,reason:s.status})
      }
    }
    return excluded
  }
  function exportReview(p,games) {
    const all=p.kind==='backup'
    const excluded=all?backup(games):[]
    const records=[...selection.values()]
    const calendars=records.some(item=>item.calendar)
    page((excluded.length?'Partial · ':'')+(all?'Back Up All Saves':'Review export'),
      quantity(records.length,'file')+' · '+size(records.reduce((n,r)=>n+r.bytes,0))+' · '+excluded.length+
      ' excluded · Plaintext. '+(calendars ? 'Includes mindfulness activities and dates.' : 'Share only with people you trust.'))
    const groups=new Map()
    for (const r of records) {
      if (!groups.has(r.id)) groups.set(r.id,{ id:r.id, generation:r.generation, selection:[] })
      check(groups.get(r.id).generation===r.generation,'STALE')
      groups.get(r.id).selection.push(r.key)
    }
    if (records.length) desktop(all?'Create backup…':'Export…',
      'Choose a folder. Existing files are never replaced.',()=>{
        return ask('Export '+quantity(records.length,'file')+'?',
          'Anyone with this copy can read the selected progress, names and whole scorebooks. '+
          (calendars?'Includes mindfulness activities and dates. ':'')+
          (all?'History and pins stay here. ':'') + excluded.length+' excluded.','Choose Folder',()=>{
            stage={ type:'export',groups:[...groups.values()],excluded,all,count:records.length }
            return effect('destination')
          })
      })
    for (const item of excluded) row('Excluded · '+(games.find(g=>g.id===item.cartridgeId)?.title||'Game'),item.reason)
    for (const item of records) row(item.title+' · '+item.label,item.summary,size(item.bytes))
    if (!view.rows.length) row('No active saves','No files available to back up.','',previous)
  }
  function publish() {
    check(stage?.type==='export','STALE')
    const { groups,excluded,all,count }=stage
    for (const group of groups) {
      const g=lookup(group.id)
      check(!g.reason && g.s?.generation===group.generation,'STALE')
    }
    const result=archive.emit(groups,excluded,all)
    return effect('publish',{...result,files:count,excluded:excluded.length})
  }
  function groupsPage() {
    check(stage?.type==='import','STALE')
    page('Review games','Current local profile · Confirm each game separately. Each approved group commits independently.')
    for (const group of stage.groups) {
      const g=library().find(x=>x.id===group.id)
      const issue=group.result || (!g?.installed ? 'Install this game first' :
        g.reason ? g.status : g.c?.model!==group.model ? 'Incompatible model' : null)
      row(g?.title||group.id,issue||'Compare incoming and local progress.',quantity(group.count,'file'),issue?null:()=>{
        const {review}=archive.preview(permitted(g),group)
        return child('compare',{id:g.id,group,review,choices:new Map()})
      },{game:g?.id})
    }
    for(const x of stage.excluded) row('Excluded · '+x.cartridgeId,x.reason)
  }
  function compare(p,g) {
    const {review,choices}=p
    check(g.s?.generation===review.generation,'STALE')
    page(g.title,'Review imports · '+choices.size+' selected · All others stay unchanged.')
    if (choices.size) row('Review changes','Review destinations and any history cleanup.',String(choices.size),
      ()=>child('changes',{id:g.id,compare:p}))
    for (const r of review.rows) {
      const choice=choices.get(r.key)
      row((g.shared?'Whole scorebook':r.role==='calendar'?'Mindfulness calendar':r.label||'Incoming save')+(r.count>1?' ×'+r.count:''),
        r.kind+' · '+(r.summary||'Unavailable'),choice ? (choice.slot?file(g,choice.slot):'Archive') : 'Skip',
        ()=>child('incoming',{id:g.id,r,compare:p}))
    }
  }
  function incoming(p,g) {
    const {r,compare}=p
    const choices=compare.choices
    page(r.role==='calendar'?'Mindfulness calendar':r.label || g.title,r.kind+' · '+(r.gameVersion?'v'+r.gameVersion:'Version unknown')+' · '+date(r.savedAt))
    row('Incoming'+(r.sourceSlot?' · '+file(g,r.sourceSlot):''),r.summary||r.disabled,size(r.length))
    if (r.current) row('Current · '+file(g,r.current.slot),r.current.summary,date(r.current.savedAt))
    if (g.shared) row('All players switch together','Includes shared records and unlocks. Local settings stay here.')
    row('Skip','Keep current progress.','',()=>{ choices.delete(r.key); return previous() })
    const items=[...choices.values()].filter(x=>x.key!==r.key)
    for (const action of r.actions) {
      const slots = action==='archive' ? [undefined] : action==='add'||action==='copy' ? r.free : [r.current.slot]
      for (const slot of slots) {
        const choice={key:r.key,action,slot}
        let allowed=true
        try { planner.selection(compare.review.rows,[...items,choice]) } catch { allowed=false }
        const update = ['advance','switch','incoming'].includes(action)
        const detail=allowed ? update ? 'Replace active progress and keep it in History.' :
          action==='archive'?'Keep inactive in Save History.':'Only an empty file can be used.' :
          'Already selected. Deselect the other change first.'
        const choose = pin=>{ choices.set(r.key,{...choice,pin}); return previous() }
        row(options[action]+(slot&&!g.shared?' · '+file(g,slot):''),detail,
          r.suggested?.action===action && r.suggested?.slot===slot?'Suggested':'',allowed?()=>choose(false):null)
        if (action==='archive') row('Archive and pin','Keep this version outside automatic cleanup.','',()=>choose(true))
      }
    }
  }
  function changes(p,g) {
    const { group,review,choices }=p.compare
    const c=permitted(g), b=db.ready(c,review.generation)
    const items=[...choices.values()]
    const selected=planner.selection(review.rows,items)
    const expired=db.expiring(b,selected.flatMap(({row,action,pin})=>
      action==='archive'?[{record:{saveId:row.saveId,revisionId:row.revision},pinned:pin}]:
        ['incoming','advance','switch'].includes(action)?[{record:row.current}]:[]))
    const updates=selected.filter(r=>['incoming','advance','switch'].includes(r.action)).length
    const detail=quantity(updates,'active version')+' will move to History. '+(review.rows.length-items.length)+' skipped.'+expiry(expired)
    page('Confirm changes',g.title+' · '+detail)
    desktop('Import '+quantity(items.length,'file')+'…','Only this game will change. Review every destination below.',()=>
      ask('Import into '+g.title+'?',detail+' Imported data is readable by this game.'+
        (g.shared?' All players and shared records change together.':''),'Import',()=>{
        const fresh=permitted(lookup(g.id))
        check(hash(fresh)===hash(c),'STALE')
        const again=archive.preview(fresh,group)
        check(again.review.digest===review.digest,'STALE')
        const result=db.apply(fresh,again.review,items,again.load,true)
        const {added,updated,archived,skipped}=result.counts
        group.result=added+' added · '+updated+' updated · '+archived+' archived · '+skipped+' skipped'
        group.operation=result.operation
        while (here()?.kind!=='groups') stack.pop()
        return { ...notice('Import saved',g.title+' · '+group.result),cleanup:g.id,operation:result.operation }
      }),true)
    for (const {row:r,action,slot,pin} of selected) row(options[action]+(slot && !g.shared?' · '+file(g,slot):''),
      (r.label||'')+' · '+r.summary,pin?'Pinned':'')
    row('Cancel','Return without writing.','',previous)
    if (p.first!==false) {p.focus=view.rows.length-1; p.first=false}
  }

  const photos = () => env.photos?.items || []
  const photoBytes = (items=photos()) => env.photos?.failed ? null : items.reduce((n,x)=>n+x.bytes,0)
  const photoSummary = () => env.photos?.failed ? 'Gallery unavailable' :
    quantity(photos().length,'screenshot')+(env.photos?.skipped ? ' · '+env.photos.skipped+' unreadable or duplicate' : '')
  const photoPageSize = 12
  const newest = (a,b) => b.captured-a.captured || b.saved-a.saved || a.id.localeCompare(b.id)
  const fitsGallery = items => items.length <= 4096 && photoBytes(items) <= 16*1024*codec.MiB

  // The origin ID survives renames and uninstalls. The empty ID is reserved
  // for console captures, regardless of which game was selected on Home.
  function albums() {
    const groups = new Map()
    for (const item of photos()) {
      const key = item.gameID
      if (!groups.has(key)) groups.set(key,{key,items:[],bytes:0})
      const group = groups.get(key)
      group.items.push(item)
      group.bytes += item.bytes
      if (!group.latest || newest(item,group.latest)<0) group.latest=item
    }
    const counts = new Map()
    for (const group of groups.values()) {
      group.title = group.key ? group.latest.title : 'TeleOS'
      counts.set(group.title,(counts.get(group.title)||0)+1)
    }
    for (const group of groups.values()) {
      group.note = !group.key ? 'Console' : counts.get(group.title)>1 ? group.key : ''
    }
    return groups
  }

  // Recheck the reviewed scope after native confirmation. Never resolve a
  // destructive action by title, a row number or a fresh list of filenames.
  function confirmPhotos(group,items,remove=false) {
    const scope = group ? group.items : photos()
    const fingerprint = list => hash(list.map(x=>[x.id,x.bytes,x.revision,x.gameID]).sort((a,b)=>a[0].localeCompare(b[0])))
    const digest = fingerprint(scope)
    const ids = items.map(item=>item.id)
    const count = quantity(ids.length,'screenshot')
    const source = group ? group.title+(group.key ? ' ('+group.key+')' : ' console') : 'Your Gallery'
    const summary = source+' · '+size(photoBytes(items))+'. '
    if (!remove && !fitsGallery(items)) {
      return notice('Gallery too large for one export','Open each game to export its screenshots separately. Large groups can be exported one page at a time.')
    }
    const warning = remove ?
      'Permanently delete every listed screenshot in this group, including other pages. This cannot be undone. Export a copy first. Saves and other groups stay unchanged.' :
      'Includes images, game titles and capture times. Anyone with the copy can view them.'+
        (!group && env.photos.skipped ? ' '+env.photos.skipped+' unavailable files will stay here.' : '')
    return ask((remove?'Delete ':'Export ')+count+'?',summary+warning,remove?'Delete':'Choose Folder',()=>{
      const fresh = group ? albums().get(group.key)?.items : photos()
      check(!env.photos?.failed && fresh && digest===fingerprint(fresh),'STALE')
      return remove ? effect('galleryDeleteGroup',{ids,gameID:group.key}) : effect('galleryExport',{ids})
    })
  }

  function gallery(p) {
    page('Gallery',photoSummary()+(env.photos?.failed?'':' · '+size(photoBytes())))
    if (env.photos?.failed) {
      row('Check access to your gallery','Reopen Save Data to try again.','',previous)
      return
    }
    const groups = [...albums().values()]
    const order = p.sort || 0
    groups.sort((a,b)=>(order===0 ? b.bytes-a.bytes : order===1 ? b.items.length-a.items.length : 0) ||
      a.title.localeCompare(b.title) || a.key.localeCompare(b.key))
    if (groups.length>1) row('Sort by','Select to change order.',['Size','Screenshots','Title'][order],
      ()=>{ p.sort=(order+1)%3; return draw() })
    if (photos().length) desktop('Export gallery…','Copy all readable screenshots and their descriptions.',
      ()=>confirmPhotos(null,photos()))
    desktop('Import gallery…','Review an exported gallery. Existing photos are never replaced.',()=>effect('galleryPick'))
    if (!p.opened && groups.length) p.focus=view.rows.length
    p.opened=true
    for (const group of groups) {
      const detail = [quantity(group.items.length,'screenshot'),group.note].filter(Boolean).join(' · ')
      row(group.title,detail,size(group.bytes),()=>child('album',{gameID:group.key}),
        group.key ? {game:group.key,icon:'game'} : {icon:'photos'})
    }
  }

  function album(p) {
    const group = albums().get(p.gameID)
    if (!group) return previous()
    const {items,title,note} = group
    items.sort(newest)
    const pages = Math.ceil(items.length/photoPageSize)
    const at = p.at = Math.min(p.at || 0,pages-1)
    const visible = items.slice(at*photoPageSize,(at+1)*photoPageSize)
    const range = pages>1 ? 'Page '+(at+1)+' of '+pages : ''
    page(title,[quantity(items.length,'screenshot'),size(group.bytes),range,note].filter(Boolean).join(' · '))
    const step = delta => { p.at+=delta; p.opened=false; return draw() }
    if (at) row('Previous page','Newer screenshots','',()=>step(-1))
    if (!p.opened) p.focus=view.rows.length
    p.opened=true
    for (const item of visible) {
      row(item.date,item.detail,size(item.bytes),()=>child('photo',{item}),{icon:'photos',photo:item.id})
    }
    if (at+1<pages) row('Next page','Older screenshots','',()=>step(1))
    if (fitsGallery(items)) {
      desktop('Export screenshots…','Copy all '+quantity(items.length,'screenshot')+' in this group.',
        ()=>confirmPhotos(group,items))
    } else {
      desktop('Export this page…','Too large for one export. Copy each page separately.',
        ()=>confirmPhotos(group,visible))
    }
    desktop('Delete all screenshots in group…','Permanently remove '+quantity(items.length,'screenshot')+
      ' · '+size(group.bytes)+'.',()=>confirmPhotos(group,items,true),true)
  }
  function photo(p) {
    const {item}=p
    page(item.title,item.date+' · '+exact(item.bytes))
    row('Screenshot',item.detail,size(item.bytes),null,{icon:'photos',photo:item.id})
    desktop('Delete screenshot…','Permanent. Export the gallery first to keep a copy.',()=>
      ask('Delete this screenshot?',item.title+' · '+item.date+' · '+item.detail+'. This cannot be undone.','Delete',()=>{
        check(photos().some(x=>x.id===item.id && hash(x)===hash(item)),'STALE')
        return effect('galleryDelete',{id:item.id})
      }),true)
  }
  function draw() {
    const p=here()
    if (!p) return {exit:true}
    const g=p.id?lookup(p.id):null
    switch (p.kind) {
      case 'gallery': gallery(p); break
      case 'album': album(p); break
      case 'photo': photo(p); break
      case 'game': gamePage(g); break
      case 'versions': versions(g); break
      case 'record': recordPage(g,p); break
      case 'pick': pick(g); break
      case 'reviewExport':
      case 'backup': exportReview(p,library()); break
      case 'import':
        page('Import Saves',g?g.title+' · Only this game can change.' :
          'Current local profile · Review each game before importing. Original files stay untouched.')
        desktop('Choose save package…','Open a .teleos-save file.',()=>effect('pick',{set:false}))
        desktop('Open backup…','Choose index.json inside a .teleos-backup folder.',()=>effect('pick',{set:true}))
        break
      case 'groups': groupsPage(); break
      case 'compare': compare(p,g); break
      case 'incoming': incoming(p,g); break
      case 'changes': changes(p,g); break
      case 'notice':
        page(p.title,p.detail)
        row('Done','Return to Save Data.','',previous)
        break
      default: listing(p,library())
    }
    view.focus=p.focus=Math.max(0,Math.min(view.rows.length-1,p.focus))
    view.screen=host.uuid()
    view.depth=stack.length
    return view
  }
  return function dispatch(command) {
    current=command
    if (command.env) env=command.env
    const {action,index,desktop:authorized}=command
    if (action==='open') {
      check(Object.prototype.hasOwnProperty.call(names,command.section))
      selection=new Map()
      stack=[]
      stage=pending=confirmed=null
      return child(command.section,{id:command.id})
    }
    check(here() && view,'STALE')
    if (action==='cancel') {
      pending=confirmed=null
      return draw()
    }
    if (pending) {
      check(command.nonce===pending.nonce && authorized,'CANCELLED')
      const prev=pending
      pending=null
      if (action==='confirm' && prev.type==='ask') {
        const exec=confirmed
        confirmed=null
        return exec()
      }
      if (action==='publish' && prev.type==='destination') return publish()
      if (action==='picked' && prev.type==='pick') {
        check(prev.set === (command.indexText!=null))
        const result=archive.inspect(command.indexText,command.count)
        if (here().id) result.groups=result.groups.filter(g=>g.id===here().id)
        check(result.groups.length,'UNSUPPORTED')
        stage={type:'import',...result}
        return child('groups')
      }
      if (action==='galleryPicked' && prev.type==='galleryPick') {
        const {count,conflicts,duplicates,bytes,digest}=command
        const summary=duplicates+' already present · '+quantity(conflicts,'conflict')+' skipped · '+exact(bytes)
        if (!count) return notice('No new screenshots',summary)
        return ask('Add '+quantity(count,'screenshot')+'?',summary+'. Existing screenshots will stay unchanged.',
          'Import',()=>effect('galleryCommit',{digest}))
      }
      if (action==='result' && ['publish','galleryExport','galleryDelete','galleryDeleteGroup','galleryCommit'].includes(prev.type)) {
        if (prev.type==='galleryDelete' || prev.type==='galleryDeleteGroup') {
          stack.pop()
          if (here()?.kind==='album' && !photos().some(item=>item.gameID===here().gameID)) stack.pop()
          if (here()?.kind==='album') here().opened=false
        }
        if (prev.type==='publish') {
          selection.clear()
          if (here().kind==='reviewExport') stack.pop()
        }
        return notice(command.title,command.detail)
      }
      check(false,'STALE')
    }
    if (action==='refresh') return draw()
    if (action==='back') return previous()
    check(action==='choose' && command.screen===view.screen && typeof actions[index]==='function','STALE')
    here().focus=view.focus=index
    if (view.rows[index].desktop && !authorized) {
      return notice('Mouse or keyboard required','Use a mouse or keyboard in windowed mode to change or transfer data.')
    }
    return actions[index]()
  }
}
if (typeof module !== 'undefined') module.exports = saveDesk
