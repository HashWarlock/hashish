'use strict';

// A Vroom address names a record. Neither the local listener address nor
// its session fragment belongs in a link, reference, or handoff recipe.
const roomAddress = room => 'vroom://' + room.product + '/' + room.id;
const entryAddress = (room,entry) => roomAddress(entry.inherited ?
  {product:room.product,id:entry.sourceId} : room) + '/entry/' + entry.revision;
const recordAddress = (room,hash) => roomAddress(room) + '/record/' + hash.slice(7);
const fileAddress = (room,path) => roomAddress(room) + '/file/' + room.revision + '/' + path;
const turn = entry => ['message','generate'].includes(entry.action) ||
  (['respond','reset'].includes(entry.action) && typeof entry.message === 'string' && entry.message.length > 0);
function completionNotice(result,empty=false) {
  const code=globalThis.VroomPanes.completion_notice(result?.stopReason==='length', result?.contextOverflow===true, empty, result?.recoverableLength===true);
  return ['', 'Reported input exceeded the context window.', 'Output limit reached. The answer may be incomplete.',
    'Output limit reached with little context space remaining.', 'Output limit reached. No text returned.',
    'No text returned. The prompt used at least 99% of the context window.',
    'The answer stopped early. Review it before continuing.',
    'The answer stopped early. The prompt nearly filled the context window.',
    'The model stopped early without returning text.',
    'No text returned. The model stopped early with little context space left.'][code];
}
function composerText(input,optional=false) {
  const text = input.value.trim();
  const bytes = new TextEncoder().encode(text).length;
  switch (globalThis.VroomPanes.composer_input(optional,input.value.length > 0,bytes)) {
    case 1: return '';
    case 2: return text;
    default: return null;
  }
}
// A checkpoint advances the room revision but does not occupy a transcript
// row. Search, paging and display must all count the same visible entries.
const timelineEntries = room => room.entries.filter(entry => entry.action !== 'preview');
const canReadRooms = p => p?.permissions.includes('map.view') && p.permissions.includes('vroom.read');
const acceptsRoomKey = e => globalThis.VroomPanes.key_available(e.isComposing,e.keyCode,e.defaultPrevented);

// The signed-in host resolves precedence and the viewer's private state.
// An older host may omit these fields entirely.
const sessionStates = ['idle','unread','working','failed'];
const markNumber = n => Number.isInteger(n) && n>=0 && n<=2147483647;
function applyRead(row,receipt,poll) {
  if (![row.answerRevision,row.readRevision,receipt.answerRevision,receipt.readRevision].every(markNumber)) return;
  const code=globalThis.VroomPanes.merge_answer(row.answerRevision,row.readRevision,sessionStates.indexOf(row.sessionStatus),
    receipt.answerRevision,receipt.readRevision,sessionStates.indexOf(receipt.sessionStatus),poll);
  if (code<0) return;
  row.readRevision=receipt.readRevision;
  row.sessionStatus=sessionStates[code];
}
const sessionFailures = new Map([['model_error','Model request failed'],['declined','Request declined'],
  ['context_overflow','Context limit exceeded'],
  ['interrupted','Generation interrupted'],['retry_limit','Retry limit reached'],['restart_limit','Restart limit reached'],
  ['poll_limit','Reply check limit reached'],['release_expired','Release deadline passed']]);
function sessionMark(room) {
  const status = room.sessionStatus;
  if (!sessionStates.includes(status)) return null;
  const mark = node('span','session-mark');
  mark.dataset.sessionMark = status;
  mark.dataset.address = roomAddress(room);
  if (status === 'idle') {
    mark.setAttribute('aria-hidden','true');
    return mark;
  }
  const reason = status === 'failed' && sessionFailures.get(room.failureCode);
  mark.title = reason ? 'Failed · ' + reason : status[0].toUpperCase() + status.slice(1);
  mark.setAttribute('role','img');
  mark.setAttribute('aria-label',mark.title);
  mark.append(node('i'));
  if (status === 'working') mark.append(node('i'),node('i'));
  return mark;
}

// Observe the committed answers in this scroller. A search target,
// the page browser, a preview and a room summary are never read receipts.
class AnswerReader {
  pending = new Map();
  failed = null;
  suspended = false;
  completed = 0;

  stop() {
    this.observer?.disconnect();
    this.observer = this.target = null;
  }

  clear() {
    this.stop();
    this.report = this.failed = null;
    for (const controller of this.pending.values()) controller.abort();
    this.pending.clear();
  }

  // Focus can return before the map request confirms the active account
  // and room permissions. Only a successful refresh can resume this view.
  resume() {
    if (!this.suspended || document.hidden || vrooms.pageHidden) return;
    this.suspended = false;
    requestAnimationFrame(() => this.check());
  }

  // A map poll can start before the write, then finish after its reply.
  // Retain the confirmed mark only for the same reader and exact answer.
  reconcile(products,room) {
    for (const p of products) {
      const prior = productFor(p.id);
      if (!canReadRooms(prior) || !canReadRooms(p) || p.user !== prior.user) continue;
      const known = new Map(prior.vrooms?.map(s => [s.id,s]));
      const merge = row => {
        const before = known.get(row.id);
        if (row.product === p.id && before?.product === p.id) applyRead(row,before,true);
      };
      p.vrooms?.forEach(merge);
      if (room?.product === p.id) merge(room);
    }
  }

  paintMark(summary) {
    for (const root of [document,dashboardView.host?.shadowRoot]) {
      for (const mark of root?.querySelectorAll('[data-session-mark]') || []) {
        if (mark.dataset.address !== roomAddress(summary)) continue;
        const next = sessionMark(summary);
        if (!next) continue;
        const tile = mark.closest('.tile[data-kind="room"]');
        if (tile) tile.setAttribute('aria-label',tile.dataset.label + (next.title ? ', ' + next.title : ''));
        mark.replaceWith(next);
      }
    }
  }

  // The host may have committed a read before this tab receives its
  // receipt. Keep the picker open only if applying confirmed read marks
  // to the current map reproduces the entire incoming snapshot.
  dashboardReads(result,token) {
    const changes = [];
    const products = data.products.map((p,i) => {
      const fresh = result.products[i];
      if (!canReadRooms(p) || !canReadRooms(fresh) || p.user !== fresh.user ||
          p.id !== fresh.id || !p.vrooms) return p;
      return {...p,vrooms:p.vrooms.map((room,j) => {
        const mark = fresh.vrooms?.[j];
        if (mark?.id !== room.id || mark.product !== p.id || mark.readRevision === room.readRevision) return room;
        const copy = {...room};
        applyRead(copy,mark,true);
        if (copy.readRevision !== room.readRevision) changes.push([room,copy]);
        return copy;
      })};
    });
    if (!changes.length || snapshotToken({...data,products},active) !== token) return false;
    for (const [room,copy] of changes) {
      Object.assign(room,copy);
      this.paintMark(room);
    }
    signature = token;
    return true;
  }

  warning(room) {
    if (room.readStatusUnavailable !== true) return;
    const status = muted('Read status unavailable. Refresh to retry.');
    status.setAttribute('role','status');
    status.dataset.markError = '';
    return status;
  }

  listen(change = () => this.check()) {
    document.addEventListener('visibilitychange',change);
    return () => document.removeEventListener('visibilitychange',change);
  }

  watch(room,answers,log) {
    this.stop();
    const position = [room.revision,room.resetRevision ?? 0,room.answerRevision,room.readRevision];
    if (room.readStatusUnavailable || !sessionStates.includes(room.sessionStatus) || !position.every(markNumber) ||
        !globalThis.VroomPanes.watch_answer(...position) || !('IntersectionObserver' in window)) {
      this.report = null;
      return;
    }
    const user = product.user;
    const scope = JSON.stringify([user,room.product,room.id,position[1]]);
    if (this.report?.scope !== scope) this.report = {scope,shown:0};
    const target = this.target = {room,log,user,visible:new Set(),answers};
    this.observer = new IntersectionObserver(entries => {
      if (target !== this.target) return;
      for (const {target:body,isIntersecting} of entries) {
        if (isIntersecting) target.visible.add(body);
        else target.visible.delete(body);
      }
      this.check();
    },{root:log,threshold:[0,0.01,0.5,1]});
    for (const body of answers.keys()) this.observer.observe(body);
  }

  check() {
    if (!this.target || this.suspended || busy || dialog.open || vrooms.pageHidden || mode !== 'vroom' || vrooms.files ||
        document.hidden || document.visibilityState !== 'visible' || !document.hasFocus()) return;
    const {room,log,user,visible,answers} = this.target;
    const scope = room === vrooms.current && log.isConnected && !!user && canReadRooms(product) &&
      product.user === user && product.id === room.product;
    if (!scope) return;
    const summary = product.vrooms?.find(s => s.id === room.id && s.product === room.product);
    if (!summary || summary.readStatusUnavailable || summary.revision > room.revision || !markNumber(summary.readRevision)) return;
    const view = log.getBoundingClientRect();
    for (const body of visible) {
      const revision = answers.get(body);
      if (!markNumber(revision) || !log.contains(body)) continue;
      const rect = body.getBoundingClientRect();
      const top = Math.max(0,rect.top,view.top), bottom = Math.min(innerHeight,rect.bottom,view.bottom);
      const left = Math.max(0,rect.left,view.left), right = Math.min(innerWidth,rect.right,view.right);
      const shown = bottom > top && right > left && (!body.checkVisibility || body.checkVisibility({opacityProperty:true})) &&
        body.contains(document.elementFromPoint((left+right)/2,(top+bottom)/2));
      this.report.shown = globalThis.VroomReader.shown(this.report.shown,revision,room.resetRevision ?? 0,
        room.answerRevision,shown,body.isConnected);
    }
    const answerRevision = this.report.shown;
    const key = JSON.stringify([user,room.product,room.id,answerRevision]);
    if (globalThis.VroomReader.dispatch(answerRevision,room.readRevision,summary.readRevision,room.answerRevision,
      scope,!this.suspended,navigator.onLine,this.pending.has(key),this.failed === key)) {
      this.save(room,user,answerRevision,key);
    }
  }

  async save(room,user,answerRevision,key) {
    const {product:id,id:roomId} = room;
    const controller = new AbortController();
    this.pending.set(key,controller);
    try {
      const ack = await request('vroom.seen',{id:roomId,answerRevision},id,controller.signal);
      const owner = data && productFor(id);
      if (controller.signal.aborted || !canReadRooms(owner) || owner.user !== user) return;
      if (!markNumber(ack.answerRevision) || !markNumber(ack.readRevision) ||
          !globalThis.VroomReader.receipt(answerRevision,ack.answerRevision,ack.readRevision,
            sessionStates.indexOf(ack.sessionStatus),ack.id === roomId && ack.product === id)) throw Error();
      const summary = owner.vrooms?.find(s => s.id === roomId && s.product === id);
      if (!summary) return;
      this.completed++;
      // A newer answer may have arrived during this write. Acknowledge
      // exactly what the host confirms and never undo a later read.
      for (const row of [summary,vrooms.current]) {
        if (row?.id===roomId && row.product===id) applyRead(row,ack,false);
      }
      if (summary.answerRevision !== ack.answerRevision) {
        if (summary.revision <= room.revision) refresh(active,true);
        return;
      }
      // A reply can land after navigating back to a map or dashboard.
      // Update the snapshot along with the marks so an identical poll
      // preserves the open tile picker, layout, selection and chat.
      signature = snapshotToken(data,active);
      this.paintMark(summary);
    } catch {
      const target = this.target;
      if (!controller.signal.aborted && target?.user === user && target.room.product === id &&
          target.room.id === roomId && this.report?.shown === answerRevision) {
        // A refusal triggers one access check. Quiet polls, repaints and
        // scroll events cannot keep submitting the same failed write.
        this.failed = key;
        if (!navigator.onLine) return;
        tell('Could not save read status. Refresh to retry.',true);
        refresh(active,true);
      }
    } finally {
      if (this.pending.get(key) === controller) this.pending.delete(key);
    }
  }
}

function pollLabel(task) {
  const count = task.deferred?.count, limit = task.maxPolls;
  if (!markNumber(count) || !markNumber(limit)) return '';
  const n = globalThis.VroomPanes.poll_number(count,limit,task.status === 'running');
  return n ? 'Check ' + n + ' of ' + limit : '';
}

function generationDeadline(task) {
  if (task.deferred && !pollLabel(task)) return 0;
  const ms = value => Number.isSafeInteger(value) ? value : 0;
  return globalThis.VroomPanes.generation_deadline(!!task.retry,ms(task.retry?.at),ms(task.deferred?.at));
}

const waitingForAnswer = task => task.kind === 'generation' && task.status === 'pending' &&
  task.waitingFor && !(Number.isSafeInteger(task.readyRevision) && task.readyRevision > 0);
const taskActor = () => product.capabilities?.agents?.[0]?.name + '@' + product.user;

const deadlineTime = at => Number.isSafeInteger(at) && at > 0 && at <= 8640000000000000 && new Date(at).toLocaleString([],{
  month:'short',day:'numeric',hour:'numeric',minute:'2-digit',second:'2-digit',
});

const localTime = at => Number.isSafeInteger(at) && at > 0 && at <= 8640000000000000 && new Date(at).toLocaleString([],{
  year:'numeric',month:'short',day:'numeric',hour:'numeric',minute:'2-digit',timeZoneName:'short',
});

// The host owns the release record. A malformed sleep never exposes a start.
function wakeState(task,now=Date.now()) {
  if (task.status !== 'sleeping' || task.kind !== 'generation' || task.attempt !== 0 ||
      task.waitingFor || task.afterTaskId || (task.wakeAt !== undefined && (!task.wakeAt || !Number.isSafeInteger(task.wakeAt))) ||
      (task.waitForRelease !== undefined && task.waitForRelease !== true) ||
      (task.released !== undefined && (task.released !== true || !task.waitForRelease))) return 0;
  const mode = task.released ? 3 : task.waitForRelease ? 2 : 1;
  return globalThis.VroomPanes.generation_timing(mode,now,task.wakeAt ?? 0);
}

function promptTiming(draft,remember,submit,supervised) {
  const options = node('div','room-timing-options'), date = node('input'), hint = muted('');
  const state = {...(draft?.timing || {mode:0,start:'',expiry:''})};
  date.type = 'datetime-local';
  date.id = 'vroom-wake-at';
  hint.id = 'vroom-timing-hint';
  date.setAttribute('aria-describedby',hint.id);
  const label = node('span'), field = node('label','',label,date);
  const view = node('fieldset','room-timing',node('legend','','When to start'),options,field,hint);
  // A nonexistent local time can be normalized forward during a DST change.
  // Compare the local components to the input before sending an instant.
  const instant = () => {
    if (date.disabled || !date.value) return 0;
    const local = new Date(date.value), ms = local.getTime();
    return ms - local.getTimezoneOffset()*60000 === date.valueAsNumber ? ms : NaN;
  };
  const describe = () => {
    const zone = localTime(instant()) || Intl.DateTimeFormat().resolvedOptions().timeZone;
    const help = state.mode === 2 ? (date.value ? 'Release before this time. Expired prompts cannot run.' :
      'Only you can release this prompt. Leave the deadline blank to hold indefinitely.') :
      supervised ? 'The room worker can start when due.' : 'Start manually in Vroom tasks when due.';
    hint.textContent = zone + ' · ' + help;
  };
  function show() {
    const hold = state.mode === 2;
    date.setCustomValidity('');
    field.hidden = date.disabled = hint.hidden = !state.mode;
    date.required = state.mode === 1;
    label.textContent = hold ? 'Release deadline (optional)' : 'Local date and time';
    date.value = hold ? state.expiry : state.start;
    submit.textContent = ['Generate response','Schedule prompt','Hold prompt'][state.mode];
    describe();
  }
  for (const [mode,text] of ['Now','Schedule','Hold'].entries()) {
    const input = node('input');
    input.type = 'radio';
    input.name = 'timing';
    input.checked = mode === state.mode;
    input.onchange = () => {
      state.mode = mode;
      show();
      remember();
    };
    options.append(node('label','',input,text));
  }
  date.oninput = () => {
    date.setCustomValidity('');
    state[state.mode === 2 ? 'expiry' : 'start'] = date.value;
    describe();
    remember();
  };
  show();
  function fields() {
    const wakeAt = instant();
    switch (globalThis.VroomPanes.generation_timing(state.mode,Date.now(),wakeAt)) {
      case 1: return {};
      case 2: return {wakeAt};
      case 4: return wakeAt ? {waitForRelease:true,wakeAt} : {waitForRelease:true};
      default:
        date.setCustomValidity('Choose a valid future time in your local time zone.');
        date.reportValidity();
        return null;
    }
  }
  return {view,state,fields};
}

function canAttachFiles(p) {
  return canReadRooms(p) && p.permissions.includes('vroom.context') &&
    p.permissions.includes('vroom.generate') && pluginEnabled(p,'pi.context');
}

function validTaskFiles(owner,task) {
  const refs = task.attachments;
  return canAttachFiles(owner) && Array.isArray(refs) && refs.length > 0 && refs.length <= 4 &&
    refs.every(ref=>validFilePath(ref?.path) && Number.isSafeInteger(ref.revision) && ref.revision > 0 &&
      typeof ref.digest === 'string' && /^sha256:[0-9a-f]{64}$/.test(ref.digest)) &&
    new Set(refs.map(ref=>ref.path)).size === refs.length;
}

function taskFiles(task,room) {
  if (!validTaskFiles(product,task)) return [];
  const list = node('ul','room-task-files');
  for (const ref of task.attachments) {
    const name = room ? button(ref.path,() => openAttachment(room,task,ref),'link') : ref.path;
    if (room) {
      name.setAttribute('aria-haspopup','dialog');
      name.setAttribute('aria-label','Open attached '+ref.path+' at revision '+ref.revision);
    }
    list.append(node('li','',name,' · Revision '+ref.revision+' · '+short(ref.digest)));
  }
  return [node('div','',node('strong','','Attached files'),list)];
}

// Verify the full batch before rendering any file. A clipped prefix cannot
// be checked against a whole-file digest. Keep omitted bytes on the server.
async function verifiedFiles(packet,room,refs,index) {
  if (packet?.id !== room.id || packet.product !== room.product || packet.revision !== room.revision ||
      packet.trust !== 'untrusted' || !Number.isSafeInteger(packet.bytes) || packet.bytes < 1 || packet.bytes > 32768 ||
      typeof packet.digest !== 'string' || !/^sha256:[0-9a-f]{64}$/.test(packet.digest) ||
      !Array.isArray(packet.attachments) || packet.attachments.length !== refs.length) return false;
  const encoder = new TextEncoder();
  for (const [i,ref] of refs.entries()) {
    const item = packet.attachments[i], file = index.get(ref.path);
    if (item?.path !== ref.path || item.revision !== ref.revision || item.digest !== ref.digest ||
        item.bytes !== file.bytes || item.trust !== 'untrusted' || Object.keys(item).length !== 8 ||
        typeof item.truncated !== 'boolean' ||
        typeof item.content !== 'string' || item.content.length > 4096 || /[\0\uD800-\uDFFF]/u.test(item.content) ||
        item.lines !== item.content.split('\n').length || item.lines > 120) return false;
    const bytes = encoder.encode(item.content);
    if (bytes.length > 4096 || bytes.length > file.bytes) return false;
    if (item.truncated) {
      // Current saved files fit the byte cap, so only the line cap can clip them.
      if (bytes.length >= file.bytes || item.lines !== 120) return false;
    } else {
      // The server's TextDecoder removes a leading UTF-8 BOM.
      const full = file.bytes === bytes.length + 3 ? encoder.encode('\uFEFF'+item.content) : bytes;
      if (full.length !== file.bytes || !await matchesReviewDigest(file,full)) return false;
    }
  }
  return true;
}

// Sharing saved declarations and saving new matches are independent.
// The offers, approvals and shared budget belong only to the open prompt.
function promptDiscovery(room,provider,live,remember,updateSubmit) {
  const review=button('Review available tools',load), status=muted('');
  status.setAttribute('role','status');
  const allow=node('input');
  allow.type='checkbox';
  allow.name='allowToolSearch';
  allow.autocomplete='off';
  const consent=node('label','room-include-tools',allow,'Allow tool search for this prompt');
  const limit=node('select'), budget=node('label','','Maximum tool calls',limit);
  limit.setAttribute('aria-label','Maximum tool calls');
  limit.autocomplete='off';
  const view=node('div','stack',review,status,consent,budget);
  let pending, reviewed, approved=0;
  const current=()=>reviewed && reviewed.provider===provider() && live();
  const ready=()=>!pending && (!allow.checked || (current() && approved>=2 &&
    approved<=reviewed.provider.maxToolCalls && String(approved)===limit.value));
  function option(name,label) {
    const input=node('input'), choice=node('label','room-include-tools',input,label), note=muted('');
    let confirmed=false;
    input.type='checkbox';
    input.name=name;
    input.autocomplete='off';
    note.id='vroom-'+name+'-note';
    input.setAttribute('aria-describedby',note.id);
    input.onchange=()=>{
      if (!allow.checked || !ready() || input.disabled) return reset();
      confirmed=input.checked;
      remember();
    };
    view.append(choice,note);
    return {
      reset(text) {
        input.checked=confirmed=false;
        choice.hidden=note.hidden=input.disabled=!allow.checked || !text;
        note.textContent=input.disabled ? '' : text;
      },
      approved:()=>confirmed && input.checked && !input.disabled,
    };
  }
  const includeSaved=option('includeSavedTools','Include saved catalog tools');
  const save=option('saveToolMatches','Save matches to my tools');
  function resetOptions() {
    includeSaved.reset(reviewed?.withSaved && 'Available from the first call · '+reviewed.withSaved.names.join(', '));
    save.reset('Matches are saved privately in this Vroom as they load. Future use requires your approval.');
  }
  function reset() {
    const op=pending;
    pending=reviewed=null;
    approved=0;
    op?.abort();
    view.hidden=!provider();
    review.disabled=false;
    status.hidden=consent.hidden=allow.disabled=budget.hidden=limit.disabled=true;
    status.textContent='';
    allow.checked=false;
    resetOptions();
    limit.replaceChildren();
    if (op) updateSubmit();
  }
  async function load() {
    const row=provider();
    if (!row || !live() || pending) return;
    reset();
    const op=pending=new AbortController();
    review.disabled=true;
    status.hidden=false;
    status.textContent='Checking available tools…';
    updateSubmit();
    let offer;
    try {
      const result=await request('vroom.read',{id:room.id,toolSetting:true},room.product,op.signal);
      offer=RoomProviderMenu.searchOffer(result,room);
    } catch {}
    if (op!==pending || !live() || provider()!==row) return;
    pending=null;
    review.disabled=false;
    if (offer) {
      reviewed={provider:row,digest:offer.digest,withSaved:offer.withSaved};
      status.textContent='Available tools · '+offer.names.join(', ')+
        '. Tool search and catalog reads share one limit. The model receives each result.';
      consent.hidden=allow.disabled=false;
      for (let n=2;n<=row.maxToolCalls;n++) limit.add(new Option(n+' calls',String(n)));
    } else status.textContent='Tool search unavailable. Check the room revision and access.';
    updateSubmit();
  }
  allow.onchange=()=>{
    if (!current()) return reset();
    approved=allow.checked ? 2 : 0;
    limit.value='2';
    budget.hidden=limit.disabled=!allow.checked;
    resetOptions();
    remember();
  };
  limit.onchange=()=>{
    const n=Number(limit.value);
    if (!current() || !allow.checked || !Number.isInteger(n) || n<2 || n>reviewed.provider.maxToolCalls) reset();
    else {
      approved=n;
      resetOptions();
    }
    remember();
  };
  const permission=()=>{
    if (!allow.checked || !ready()) return null;
    const saved=includeSaved.approved() && reviewed.withSaved;
    return {allowToolSearch:true,toolSearchDigest:saved ? saved.digest : reviewed.digest,
      includeTools:true,allowToolCalls:true,toolCallLimit:approved,
      ...(saved ? {includeSavedTools:true} : {}),...(save.approved() ? {saveToolMatches:true} : {})};
  };
  return {view,reset,ready,permission};
}

function promptReferences(room,draft,remember,submit,prompt,selected,canRetain,afterTaskId) {
  const owner = product, revision = room.revision;
  const copy = ({path,digest,revision}) => ({path,digest,revision});
  let refs = (draft?.attachments || []).map(copy);
  if (!canAttachFiles(owner) && !refs.length) return;
  const view = node('section','stack room-attachments');
  view.setAttribute('aria-label','Lifecycle file attachments');
  const chooser = node('select'), status = muted(''), list = node('div','stack'), previews = node('div','stack');
  const load = button('Attach files',()=>readIndex(true)), add = button('Add file',()=>addFile(chooser.value));
  const preview = button('Preview files',review);
  const controls = node('div','room-file-picker',node('label','','Saved file',chooser),add);
  load.id = 'vroom-attach-files';
  chooser.id = 'vroom-attachment';
  chooser.setAttribute('aria-label','Saved file');
  preview.id = 'vroom-preview-files';
  previews.id = 'vroom-file-previews';
  status.setAttribute('role','status');
  const engine = canAttachFiles(owner) && globalThis.VroomMentions;
  const composer = globalThis.VroomPrompt;
  let inline, transfer;
  const field = () => inline?.field || prompt;
  const selection = () => inline ? inline.selection() :
    {text:prompt.value,start:prompt.selectionStart,end:prompt.selectionEnd};
  const focus = () => inline ? inline.focus() : prompt.focus();
  const menu = node('div','room-mentions'), suggestions = node('div'), feedback = muted('');
  const hint = muted('Type @ to find a saved file.');
  const close = button('Close',()=>{ dismiss(); focus() },'link');
  close.setAttribute('aria-label','Close suggestions');
  suggestions.id = 'vroom-file-mentions';
  suggestions.tabIndex = -1;
  suggestions.setAttribute('role','listbox');
  suggestions.setAttribute('aria-label','Saved file suggestions');
  feedback.id = 'vroom-mention-status';
  feedback.setAttribute('role','status');
  hint.id = 'vroom-mention-help';
  menu.hidden = true;
  menu.append(node('div','row',feedback,close),suggestions);
  if (engine) view.append(menu,hint);
  view.append(load,controls,list,preview,status,previews);
  let index, pending, reviewed, fragment, composing, browsing, unavailable;
  const permitted = p => p?.id === room.product && p.user === owner.user && canAttachFiles(p);
  const live = () => view.isConnected && dialog.open && owner === product && room === vrooms.current && room.revision === revision &&
    !room.archived && permitted(product);
  const matches = ref => ref.revision === room.revision && index?.get(ref.path)?.digest === ref.digest;
  const valid = () => refs.length > 0 && refs.length <= 4 && new Set(refs.map(r=>r.path)).size === refs.length &&
    refs.every(matches);
  // Permission to describe tools lasts for this one form. Never recover
  // consent from a draft or allow a late response to change another turn.
  const include=node('input'), toolStatus=muted('');
  include.type='checkbox';
  include.name='includeTools';
  toolStatus.setAttribute('role','status');
  toolStatus.hidden=true;
  let toolRead, selectedTools=false, readNames=[], metadataNote='';
  const discovery=promptDiscovery(room,()=>{
    const row=selected();
    return !include.checked && owner.permissions.includes('vroom.write') && row?.allowToolSearch ? row : null;
  },live,remember,()=>{ submit.disabled=!canSubmit() });
  const allowRead=node('input');
  allowRead.type='checkbox';
  allowRead.name='allowToolCalls';
  allowRead.autocomplete='off';
  const readLabel=node('span'), readOption=node('label','room-include-tools',allowRead,readLabel);
  const limit=node('select'), limitLabel=node('label','','Maximum catalog reads',limit);
  limit.setAttribute('aria-label','Maximum catalog reads');
  limit.name='toolCallLimit';
  limit.autocomplete='off';
  const retain=node('input');
  retain.type='checkbox';
  retain.name='retainToolResults';
  retain.autocomplete='off';
  retain.onchange=remember;
  const retainOption=node('label','room-include-tools',retain,
    'Keep results in private room history for recovery');
  let approvedReads=0;
  const readCap=()=>include.checked && selectedTools && readNames.length ? selected()?.maxToolCalls ?? 0 : 0;
  const explain=()=>{
    if (!selectedTools) return;
    const usage=approvedReads===1 ? 'The model may use one of these tools and receive its result' :
      'The model may make up to '+approvedReads+' reads, one at a time, and receive each result';
    toolStatus.textContent=approvedReads ? usage+' · '+readNames.join(', ')+'.' : metadataNote;
  };
  const resetRead=()=>{
    discovery.reset();
    allowRead.checked=false;
    retain.checked=false;
    retainOption.hidden=retain.disabled=true;
    approvedReads=0;
    const cap=readCap();
    readOption.hidden=allowRead.disabled=!cap;
    readLabel.textContent=cap>1 ? 'Allow catalog reads for this prompt' : 'Allow one catalog read for this prompt';
    limitLabel.hidden=limit.disabled=true;
    limit.replaceChildren();
    explain();
  };
  resetRead();
  allowRead.onchange=()=>{
    const cap=readCap();
    if (!allowRead.checked || !cap) resetRead();
    else {
      approvedReads=1;
      retainOption.hidden=retain.disabled=!canRetain();
      if (cap>1) {
        limit.replaceChildren();
        for (let n=1;n<=cap;n++) limit.add(new Option(n===1 ? '1 read' : n+' reads',String(n)));
        limitLabel.hidden=limit.disabled=false;
      }
      explain();
    }
    remember();
  };
  limit.onchange=()=>{
    const n=Number(limit.value);
    if (!allowRead.checked || limit.disabled || !Number.isInteger(n) || n<1 || n>readCap()) resetRead();
    else {
      approvedReads=n;
      retain.checked=false;
      explain();
    }
    remember();
  };
  // Keep consent out of drafts, previews and provider defaults. Consume
  // it once, after validating the selected provider and form revision.
  const takePermission=()=>{
    const search=discovery.permission();
    const n=approvedReads, cap=readCap();
    const consent=allowRead.checked && n>0 && n<=cap && live() && (cap===1 || limit.value===String(n));
    const keep=consent && retain.checked && !retain.disabled && canRetain();
    resetRead();
    if (search) return search;
    return consent ? {allowToolCalls:true,...(n>1 ? {toolCallLimit:n} : {}),
      ...(keep ? {retainToolResults:true} : {})} : {};
  };
  const ready=()=>!transfer?.active() && !composing && !toolRead && discovery.ready() &&
    (!include.checked || (selectedTools && live()));
  const canSubmit = () => ready() && composer.ready(transfer?.active(),composing,pending,
    refs.length,live() && valid() && reviewed===refs);
  const metadata = () => ({...(refs.length ? {attachments:refs.map(copy)} : {}),
    ...(include.checked && selectedTools ? {includeTools:true} : {})});
  if (permitted(owner)) {
    view.append(node('label','room-include-tools',include,'Include selected tools for this prompt'),
      toolStatus,readOption,limitLabel,retainOption,discovery.view);
    include.onchange=async()=>{
      toolRead?.abort();
      toolRead=null;
      selectedTools=false;
      resetRead();
      toolStatus.hidden=!include.checked;
      toolStatus.textContent='';
      remember();
      if (!include.checked || !live()) return render();
      const op=toolRead=new AbortController();
      toolStatus.textContent='Checking your selection…';
      render();
      let names,eligible;
      try {
        const setting=await request('vroom.read',{id:room.id,toolSetting:true},room.product,op.signal);
        names=RoomProviderMenu.toolNames(setting,room);
        eligible=setting.catalogReads;
      } catch {}
      if (toolRead!==op || !live()) return;
      toolRead=null;
      selectedTools=include.checked=!!names?.length;
      readNames=selectedTools && Array.isArray(eligible) ? names.filter(n=>eligible.includes(n)) : [];
      toolStatus.textContent=metadataNote=selectedTools ?
        'The model receives names, descriptions and input schemas for '+names.join(', ')+'.' :
        names ? 'No tools selected. Type /tools find and a term in dashboard chat.' :
        'Tool selection unavailable. Check the room revision and access.';
      resetRead();
      remember();
      render();
    };
    dialog.addEventListener('close',()=>{ toolRead?.abort(); discovery.reset() },{once:true});
  }
  const invalidate = () => {
    dismiss();
    pending?.abort();
    pending = reviewed = null;
    previews.replaceChildren();
  };
  // Invalidate as soon as map.view changes, even if the next transcript
  // read is still in flight. Never let a late preview populate another form.
  // An alias can be revoked without changing the provider or room revision.
  view.checkScope = products => {
    const p = products.find(p=>p.id===room.product);
    if (!dialog.open || (permitted(p) === permitted(owner) && p?.user === owner.user &&
        p?.permissions?.includes('vroom.write') === owner.permissions.includes('vroom.write') &&
        JSON.stringify(p?.capabilities) === JSON.stringify(owner.capabilities) &&
        JSON.stringify(p?.providers) === JSON.stringify(owner.providers) &&
        p?.vrooms?.some(s=>s.id===room.id && s.revision===revision && !s.archived))) return;
    transfer?.reset();
    invalidate();
    submit.disabled = true;
    view.replaceChildren();
    dialog.close();
  };
  dialog.addEventListener('close',()=>{
    if (!dialog.open || !view.isConnected) { transfer?.reset(); invalidate() }
  },{once:true});

  function render(message='') {
    const canRead = permitted(owner);
    const stale = refs.some(r=>r.revision!==room.revision || (index && !matches(r)));
    list.replaceChildren();
    for (const [i,ref] of refs.entries()) {
      const name = canRead ? ref.path : 'file '+(i+1);
      const remove = button('Remove',()=>{
        if (inline) return inline.remove(ref);
        invalidate();
        refs = refs.filter(r=>r!==ref);
        resetRead();
        remember();
        render();
        (list.querySelector('button') || (!controls.hidden ? chooser : load.hidden ? prompt : load)).focus();
      });
      remove.setAttribute('aria-label','Remove '+name);
      list.append(node('div','row',node('span','',name+' · Revision '+ref.revision),remove));
    }
    list.hidden = !refs.length;
    load.hidden = !canRead || (browsing && !!index);
    load.disabled = !!pending;
    controls.hidden = !browsing || !index?.size;
    if (index) {
      chooser.replaceChildren(new Option('Choose a file',''));
      for (const path of index.keys()) {
        if (!refs.some(r=>r.path===path)) chooser.add(new Option(path,path));
      }
    }
    chooser.disabled = refs.length >= 4 || chooser.options.length <= 1;
    add.disabled = true;
    preview.hidden = !refs.length || !index;
    preview.disabled = !!pending || !valid();
    submit.disabled = !canSubmit();
    previews.hidden = !previews.children.length;
    if ($('#problem').textContent === 'Preview the selected files before submitting.') $('#problem').textContent = '';
    status.textContent = message || (!canRead ? refs.length ? 'File access unavailable. Remove files to continue.' : '' :
      stale ? 'Room changed. Remove outdated files and select them again.' :
      refs.length && !index ? 'Load and preview these files again or remove them.' :
      refs.length ? refs.length+' of 4 files selected. Preview before sending.' :
      browsing && index ? index.size ? 'Choose up to 4 saved files.' : 'No saved files in this Vroom.' : '');
    status.hidden = !status.textContent;
  }
  async function readIndex(manual=false) {
    if (!live() || pending) return;
    if (manual) {
      dismiss();
      browsing = true;
      if (index) {
        render();
        return (chooser.disabled ? preview : chooser).focus();
      }
    }
    const op = pending = new AbortController();
    render(manual ? 'Loading saved files…' : '');
    let result;
    try { result = await request('vroom.read',{id:room.id,files:true},room.product,op.signal) } catch {}
    if (op !== pending || !live()) return;
    pending = null;
    if (!validFileIndex(room,result) || result.files.some(f=>typeof f.digest!=='string')) {
      unavailable = true;
      dismiss();
      return render('File list unavailable. Check your access and this revision.');
    }
    unavailable = false;
    index = new Map(result.files.map(({path,digest,bytes})=>[path,{digest,bytes}]));
    render();
    if (fragment) showSuggestions();
    else if (manual) (chooser.disabled ? preview : chooser).focus();
  }
  chooser.onchange = () => { add.disabled = !chooser.value || chooser.disabled };
  function addFile(path,mention=false) {
    const file = index?.get(path);
    if (!live() || !file || refs.length >= 4 || refs.some(r=>r.path===path)) return;
    if (mention && !currentFragment()) return dismiss();
    const ref = {path,digest:file.digest,revision:room.revision};
    if (inline) {
      const end = selection().text.length;
      return inline.insert(ref,mention ? fragment : {start:end,end});
    }
    if (mention) prompt.setRangeText('',fragment.start,fragment.end,'end');
    invalidate();
    refs = [...refs,ref];
    resetRead();
    remember();
    render();
    (mention ? prompt : chooser.disabled ? preview : chooser).focus();
  }
  // The only suggestion source is the signed-in room manifest.
  function currentFragment() {
    if (!fragment || !live() || composing) return false;
    const {text,start,end} = selection();
    return text===fragment.text && start===fragment.end && end===fragment.end;
  }
  function dismiss() {
    if (!fragment) return;
    fragment = null;
    dialog.removeEventListener('cancel',cancel);
    menu.hidden = true;
    hint.hidden = false;
    suggestions.replaceChildren();
    field().removeAttribute('aria-activedescendant');
    if (!index && pending && !browsing) {
      pending.abort();
      pending = null;
      render();
    }
  }
  function cancel(e) {
    if (!fragment || !view.isConnected) return;
    e.preventDefault();
    dismiss();
  }
  function highlight(position) {
    const options = suggestions.children;
    const selected = options[position];
    if (!selected) return;
    for (const item of options) item.setAttribute('aria-selected',String(item === selected));
    field().setAttribute('aria-activedescendant',selected.id);
    selected.scrollIntoView({block:'nearest'});
  }
  function showSuggestions() {
    if (!currentFragment()) return dismiss();
    suggestions.replaceChildren();
    hint.hidden = true;
    menu.hidden = false;
    field().removeAttribute('aria-activedescendant');
    suggestions.hidden = true;
    if (refs.length >= 4) {
      feedback.textContent = 'Four files selected. Remove one to add another.';
      return;
    }
    if (!index) {
      feedback.textContent = 'Loading saved files…';
      if (!pending) readIndex();
      return;
    }
    const paths = [...index.keys()].filter(path=>!refs.some(r=>r.path===path));
    const matches = engine.complete(fragment.query,paths);
    feedback.textContent = matches.length ? 'Saved files · Enter or Tab to add' : 'No matching files.';
    for (const [i,path] of matches.entries()) {
      const option = node('div','',path);
      option.id = 'vroom-mention-'+i;
      option.dataset.path = path;
      option.setAttribute('role','option');
      option.onclick = () => { if (option.isConnected) addFile(path,true) };
      suggestions.append(option);
    }
    suggestions.hidden = !matches.length;
    highlight(0);
  }
  function suggest(e={}) {
    if (!live() || composing || e.isComposing || unavailable || document.activeElement !== field()) return dismiss();
    const {text,start,end} = selection();
    const token = engine.token(text,start,end);
    if (!token) return dismiss();
    fragment = {...token,text};
    dialog.addEventListener('cancel',cancel);
    showSuggestions();
  }
  if (engine) {
    bindPrompt(prompt);
  }
  function bindPrompt(prompt) {
    prompt.setAttribute('aria-autocomplete','list');
    prompt.setAttribute('aria-controls',suggestions.id);
    prompt.setAttribute('aria-describedby',hint.id);
    prompt.setAttribute('aria-haspopup','listbox');
    prompt.addEventListener('input',suggest);
    prompt.addEventListener('compositionstart',()=>{ composing = true; dismiss(); submit.disabled = true });
    prompt.addEventListener('compositionend',e=>{ composing = false; submit.disabled = !canSubmit(); suggest(e) });
    prompt.onselectionchange = () => { if (!currentFragment()) dismiss() };
    prompt.onblur = () => dismiss();
    // Keep focus in the prompt. Canceling pointerdown also suppresses the
    // click synthesized by WebKit for a tap, so only prevent mouse focus.
    menu.onmousedown = e => e.preventDefault();
    prompt.onkeydown = e => {
      const blocked = composing || !acceptsRoomKey(e);
      if (inline && e.key==='Enter' && !blocked) {
        const action = composer.key(true,!!fragment,e.ctrlKey || e.metaKey,
          e.shiftKey,e.repeat,matchMedia('(pointer: coarse)').matches,e.altKey,!!afterTaskId);
        if (action) {
          e.preventDefault();
          if (action===2) inline.insert('\n');
          if (action===3 && live() && canSubmit()) submit.form.requestSubmit(submit);
          return;
        }
      }
      if (!fragment || blocked || e.ctrlKey || e.metaKey || e.altKey || e.shiftKey) return;
      if (e.key === 'Escape') return cancel(e);
      if (!currentFragment()) return dismiss();
      const item = suggestions.querySelector('[aria-selected=true]');
      if (!item || !['ArrowDown','ArrowUp','Tab','Enter'].includes(e.key)) return;
      e.preventDefault();
      if (e.key === 'Enter' || e.key === 'Tab') addFile(item.dataset.path,true);
      else {
        const rows = suggestions.children;
        highlight(engine.move([...rows].indexOf(item),rows.length,e.key==='ArrowDown'?1:-1));
      }
    };
  }
  async function review() {
    if (!live() || pending || !valid()) return;
    invalidate();
    const op = pending = new AbortController();
    const args = {id:room.id,revision:room.revision,...metadata()};
    render('Loading preview…');
    let packet, verified = false;
    try {
      packet = await request('vroom.context',args,room.product,op.signal);
      if (op !== pending || !live()) return;
      verified = await verifiedFiles(packet,room,args.attachments,index);
    } catch {}
    if (op !== pending || !live()) return;
    pending = null;
    if (!verified || !valid()) return render('Preview unavailable. Check the files, access and room revision.');
    for (const item of packet.attachments) {
      const pre = node('pre','',item.content);
      pre.tabIndex = 0;
      pre.setAttribute('aria-label','Untrusted file '+item.path);
      previews.append(node('section','stack',node('strong','','Untrusted file · '+item.path),
        muted((item.truncated ? 'Clipped · ' : '')+item.bytes+' bytes total · '+item.lines+
          (item.lines===1 ? ' line shown' : ' lines shown')),pre));
    }
    reviewed = refs;
    render('Review what the model will receive. Each file is limited to 4,096 bytes or 120 lines.');
    previews.firstElementChild.scrollIntoView({block:'nearest'});
  }
function changeParts(parts) {
    const next = parts.filter(p=>typeof p!=='string');
    if (refs.length!==next.length || refs.some((ref,i)=>ref!==next[i])) {
      invalidate();
      refs = next;
      render();
    }
    // Keep only plain text in the fallback draft. A path becomes model
    // text only through the reviewed reference, never after revocation.
    prompt.value = parts.filter(p=>typeof p==='string').join('');
    resetRead();
    remember();
    suggest();
  }
  function startInline(button,restore) {
    if (inline || (!restore && !live())) return;
    dismiss();
    const parts = restore ? draft.inline.map(p=>typeof p==='number' ? refs[p] : p) :
      [prompt.value,...refs.flatMap(ref=>[' ',ref])];
    const fail = ()=>render('Choose a shorter prompt and keep each file selected only once.');
    inline = inlinePrompt(parts,changeParts,fail);
    if (!inline) return fail();
    button.hidden = true;
    prompt.hidden = true;
    prompt.required = false;
    view.prepend(inline.field);
    bindPrompt(inline.field);
    transfer?.bind(inline.field);
    hint.textContent = 'Type @ to insert a saved file. ' + (matchMedia('(pointer: coarse)').matches ?
      'Enter adds a line. Use the button to send.' : 'Enter sends. Shift + Enter adds a line.');
    if (!restore) {
      focus();
      changeParts(parts);
    }
  }
  async function savedFile(receipt) {
    if (!live()) return;
    const next = receipt.revision;
    const value = remember();
    value.attachments = [...refs.map(ref=>({...copy(ref),revision:next})),
      {path:receipt.path,digest:receipt.digest,revision:next}];
    if (inline) value.inline.push(' ',refs.length);
    delete value.includeTools;
    transfer.reset();
    invalidate();
    dialog.close();
    await vrooms.open(owner,room.id);
    const current = vrooms.current;
    if (!current || current.id!==room.id || current.product!==owner.id || !permitted(product) ||
        current.archived || current.revision!==next || dialog.open) {
      tell('File saved. Reopen the room and review the current revision.',true);
      return;
    }
    vrooms.ask(current,afterTaskId);
    if (dialog.open) $('.room-attachments')?.loadSaved?.();
  }
  if (engine && composer) {
    const editInline = button('Edit inline',()=>startInline(editInline,false));
    const actions = node('div','prompt-actions',load,editInline);
    controls.before(actions);
    if (owner.permissions.includes('vroom.write')) {
      transfer = promptUpload(room,live,()=>{
        invalidate();
        resetRead();
        remember();
        render();
      },name=>!pending && refs.length<4 && !index?.has(name) && (!refs.length || valid()),savedFile);
      actions.append(transfer.upload,transfer.choose);
      actions.after(transfer.stage);
      transfer.bind(prompt);
      view.loadSaved = () => readIndex();
    }
    if (draft?.inline) startInline(editInline,true);
  }

  render();
  const plain = () => !transfer?.active() && !refs.length && !include.checked && !allowRead.checked && !discovery.permission();
  const state = () => inline ? {inline:inline.draft(refs)} : {};
  const input = () => inline ? {value:inline.value()} : prompt;
  return {view,metadata,canSubmit,ready,resetRead,takePermission,plain,state,input,focus};
}

function generationIssue(task) {
  if (task.status === 'pending') {
    const time = deadlineTime(generationDeadline(task));
    return time ? 'Retry scheduled for ' + time : 'Retry pending';
  }
  switch (task.reason) {
    case 'predecessor_withdrawn': return 'Follow-up withdrawn';
    case 'release_expired': return 'Release deadline passed';
    case 'model_error': return 'Model request failed';
    case 'context_overflow': return 'Context limit exceeded';
    case 'interrupted': return 'Generation interrupted';
    case 'declined': return 'Generation declined';
    case 'retry_limit': return 'Retry limit reached';
    case 'poll_limit': return 'Reply check limit reached';
    case 'restart_limit': return 'Restart limit reached';
    default: return 'Generation failed';
  }
}

// A switch is a private display preference. Product permissions still gate
// each action. Older maps omit preferences and retain their original UI.
const roomPlugins = [
  ['pi.search','Search messages','Find text across Vroom conversations.'],
  ['pi.context','Context preview','View messages and pins together. Requires Search messages.'],
  ['pi.markdown-documents','Markdown reviews','Comment on saved passages and replace selected text.'],
];
function validPluginSettings(p,value) {
  return value?.product === p.id && Number.isSafeInteger(value.revision) && value.revision >= 0 &&
    Array.isArray(value.states) && value.states.length === roomPlugins.length &&
    roomPlugins.every(([name]) => value.states.some(s => s?.name === name &&
      typeof s.on === 'boolean' && typeof s.available === 'boolean')) &&
    (!value.states.find(s => s.name === 'pi.context').on || value.states.find(s => s.name === 'pi.search').on);
}
function pluginEnabled(p,name) {
  if (p.plugins === undefined) return true;
  return validPluginSettings(p,p.plugins) && p.plugins.status === 'inventory' &&
    p.plugins.states.some(s => s.name === name && s.on && s.available);
}
function canSummarize(p,room) {
  return canReadRooms(p) && !!p.user && room?.product === p.id && room.archived === false &&
    room.activeTasks === 0 && p.permissions.includes('vroom.write') && p.permissions.includes('vroom.context') &&
    pluginEnabled(p,'pi.context');
}

// Both chat surfaces inspect the raw text before trimming or echoing it.
// A mistyped command must not publish private drafting instructions.
function compactRequest(text) {
  const {compact,compactFocus} = globalThis.VroomSession;
  const command = compact(text);
  if (!command) {
    // Pasted text can hide formatting marks inside the command or use
    // one as its separator. Only use this spelling to reject a post.
    // Never execute a normalized command or change the user's focus.
    let token = '';
    for (const c of text.normalize('NFKC')) {
      if (/[\p{Default_Ignorable_Code_Point}\p{Cf}\p{Cc}]/u.test(c)) {
        if (compact(token)) break;
        continue;
      }
      if (!c.trim()) {
        if (token) break;
        continue;
      }
      token += c.toLowerCase();
      if (token.length > 8) return null;
    }
    return compact(token) ? {error:'Retype /compact in lowercase at the start of the line.'} : null;
  }
  return compactFocus(command.focus) ? command : {error:'Use one line of up to 256 UTF-8 bytes for the focus.'};
}

function pressurePolicy(policy) {
  const count = n => Number.isSafeInteger(n) && n >= 0 && n <= 10000000;
  return policy && Object.keys(policy).length === 4 && count(policy.contextWindow) &&
    count(policy.reserveTokens) && policy.reserveTokens > 0 && count(policy.backgroundTokens) &&
    count(policy.keepRecentTokens) && policy.keepRecentTokens >= 1 && policy.keepRecentTokens <= 20000 &&
    Math.max(policy.keepRecentTokens,policy.backgroundTokens) <= policy.contextWindow-policy.reserveTokens;
}

// The host estimates the text and selects a cut. Only display counts for
// the selected provider, its reviewed limits and this exact transcript.
function reviewedBudget(offer,pair,value) {
  if (!Object.hasOwn(offer,'compactionPolicies')) return Object.hasOwn(value,'profile') ? null : offer.compaction;
  if (!Array.isArray(offer.compactionPolicies) || typeof value.profile !== 'string') return null;
  const rows = offer.compactionPolicies.filter(row=>row.profile===value.profile && row.modelId===(pair.modelId || ''));
  if (rows.length!==1) return null;
  const {enabled,reserveTokens,backgroundTokens,keepRecentTokens} = rows[0];
  if (typeof enabled!=='boolean' || (!enabled && value.status!=='ready')) return null;
  if (Object.hasOwn(value,'status') && (value.enabled!==enabled || value.modelId!==rows[0].modelId)) return null;
  const policy = {contextWindow:offer.compaction.contextWindow,reserveTokens,backgroundTokens,keepRecentTokens};
  return pressurePolicy(policy) ? policy : null;
}
function validPressure(value,room,pair,offer) {
  const count = n => Number.isSafeInteger(n) && n >= 0;
  const policy = value && reviewedBudget(offer,pair,value);
  return policy && Object.keys(value).length === (offer.compactionPolicies ? 18 : 15) &&
    value.id === room.id && value.product === room.product &&
    value.revision === room.revision && value.provider === pair.provider &&
    Object.keys(policy).every(key=>value[key] === policy[key]) &&
    ['ready','background','blocking'].includes(value.status) &&
    count(value.historyTokens) && count(value.promptTokens) && value.promptTokens > 0 &&
    count(value.estimatedTokens) && value.estimatedTokens === value.historyTokens + value.promptTokens &&
    count(value.total) && value.total === room.messageCount && value.previousThrough === (room.compactedThrough || 0) &&
    count(value.through) && value.through >= value.previousThrough && value.through < Math.max(1,value.total) &&
    (value.status === 'ready' || value.through > value.previousThrough);
}

const summaryModel = value => typeof value === 'string' && /^[a-zA-Z0-9][a-zA-Z0-9_./:@-]{0,127}$/.test(value);
function validSummaryCut({entries,previousThrough,through,total,hash,previousSummary}) {
  return typeof hash === 'string' && /^sha256:[0-9a-f]{64}$/.test(hash) &&
    Number.isSafeInteger(previousThrough) && previousThrough >= 0 && Number.isSafeInteger(total) &&
    Array.isArray(entries) && entries.length > 0 && entries.length <= 100 &&
    through === previousThrough + entries.length && through < total &&
    typeof previousSummary === 'string' && !!previousThrough === !!previousSummary &&
    entries.every((e,i)=>e?.id === previousThrough+i+1 && typeof e.message === 'string' && e.message.trim() &&
      ['user','assistant'].includes(e.role) && Number.isSafeInteger(e.revision) && e.revision > 0);
}
function summaryChoices(owner,plan) {
  // Only the host can offer drafting for this exact cut. A saved room
  // default or a general generation grant cannot expand the offer.
  const {draftProviders} = plan;
  if (!owner.permissions.includes('vroom.generate') || !owner.permissions.includes('vroom.run') ||
      !Array.isArray(owner.providers) || !Array.isArray(draftProviders) || !draftProviders.length ||
      !validSummaryCut(plan)) return [];
  const names = new Set(), choices = [];
  for (const provider of draftProviders) {
    if (typeof provider?.name !== 'string' || !/^[a-z][a-z0-9._-]{0,63}$/.test(provider.name) ||
        names.has(provider.name) || (provider.modelIds !== undefined &&
          (!Array.isArray(provider.modelIds) || !provider.modelIds.every(summaryModel) ||
           new Set(provider.modelIds).size !== provider.modelIds.length))) return [];
    names.add(provider.name);
    const approved = owner.providers.filter(p=>p?.name === provider.name);
    const {draftRetry,...declared} = provider;
    if (approved.length !== 1 || JSON.stringify(approved[0]) !== JSON.stringify(declared)) return [];
    if (draftRetry !== undefined) {
      const within = (n,limit) => Number.isInteger(n) && n >= 1 && n <= limit;
      if (!draftRetry || Object.keys(draftRetry).length !== 3 || !within(draftRetry.maxRetries,8) ||
          !within(draftRetry.baseDelayMs,600000) || !within(draftRetry.maxAgentDelayMs,600000)) return [];
    }
    for (const row of RoomProviderMenu.choices([declared])) choices.push({...row,draftRetry});
  }
  return choices;
}

function summaryMessages(id,entries) {
  const list = node('ol','message-page');
  list.tabIndex = 0;
  list.setAttribute('aria-label','Messages to summarize');
  for (const entry of entries) {
    list.append(node('li','',muted('Message ' + entry.id + ' · ' + entry.role + ' · Revision ' + entry.revision +
      (entry.sourceId && entry.sourceId !== id ? ' · ' + entry.sourceId : '')),
      node('p','body',entry.message)));
  }
  return list;
}

// The host alone decides whether a failed turn can recover. Match the offer
// to the latest local failure and original prompt before displaying it.
function overflowOffer(owner,room,task) {
  if (task?.overflowReview !== true || task.kind !== 'generation' || task.status !== 'failed' ||
      task.reason !== 'context_overflow' || !canSummarize(owner,room) ||
      !owner.permissions.includes('vroom.run') || !owner.permissions.includes('vroom.generate') ||
      !Array.isArray(owner.providers) || !owner.capabilities?.agents?.[0]?.name ||
      task.actor !== owner.capabilities.agents[0].name + '@' + owner.user ||
      !task.id || typeof task.prompt !== 'string' || !task.prompt.trim() ||
      ('attachments' in task && (!validTaskFiles(owner,task) ||
        task.attachments.some(ref=>ref.revision!==task.inputRevision))) ||
      (['includeTools','allowToolCalls','retainToolResults'].some(k=>k in task) &&
       !(task.includeTools===true && task.allowToolCalls===true && task.retainToolResults===true)) ||
      ['afterTaskId','waitingFor','queuedRevision','wakeAt','waitForRelease',
       'released','retry','deferred','maxPolls','resumeRequestId','overflowInputRevision'].some(k=>k in task)) return;
  const last = room.entries.at(-1);
  if (last?.action !== 'fail' || last.inherited || last.revision !== room.revision || last.actor !== task.actor ||
      last.taskId !== task.id || last.status !== task.status || last.reason !== task.reason) return;
  const original = room.entries.findLast(turn);
  const timed = original?.wake === 'time';
  const admission = timed ? room.entries.find(e=>!e.inherited && e.revision===task.inputRevision+1) : original;
  if (timed && (admission?.action!=='hold' || admission.actor!==task.actor || 'waitForRelease' in admission ||
      !Number.isSafeInteger(admission.wakeAt) || admission.wakeAt<1 ||
      !Number.isSafeInteger(original.activatedAt) || original.activatedAt<admission.wakeAt)) return;
  if (original?.action !== 'generate' || original.inherited || (!timed && 'wake' in original) || 'afterTaskId' in original ||
      original.revision !== task.inputRevision + (timed ? 2 : 1) || admission.requestId !== task.id ||
      admission.taskId !== task.id || original.taskId !== task.id ||
      original.actor !== task.actor || original.provider !== task.provider || original.message !== task.prompt ||
      room.entries.some(e=>!e.inherited && e.taskId === task.id && e.action === 'resume')) return;
  const offers = owner.providers.filter(p=>p.name === task.provider);
  if (offers.length === 1 && offers[0].allowAutoCompact === true && pressurePolicy(offers[0].compaction) &&
      RoomProviderMenu.choices(offers).some(row=>RoomProviderMenu.approved(row,task))) return offers[0];
}

function validOverflowPlan(plan,room,offer,task) {
  const policy = plan && reviewedBudget(offer,task,plan);
  // The prompt is already the last ordinal. At least one earlier message
  // must stay with it, outside the text disclosed to the summary worker.
  if (!policy || Object.keys(plan).length !== (offer.compactionPolicies ? 13 : 12) || !validSummaryCut(plan) ||
      plan.id !== room.id || plan.product !== room.product || plan.revision !== room.revision ||
      plan.total !== room.messageCount || plan.through >= plan.total - 1 ||
      plan.previousThrough !== (room.compactedThrough || 0) ||
      ![plan.estimatedTokens,plan.retainedTokens,plan.keepRecentTokens].every(Number.isSafeInteger) ||
      plan.estimatedTokens <= plan.retainedTokens || plan.retainedTokens < plan.keepRecentTokens ||
      plan.keepRecentTokens <= policy.keepRecentTokens || plan.keepRecentTokens > 20000) return false;
  const messages = room.entries.filter(turn).slice(-plan.total);
  const prior = room.entries.findLast(e=>e.action === 'compact');
  return messages.length === plan.total && (!plan.previousThrough || prior?.message === plan.previousSummary) &&
    plan.entries.every(e=>{
      const source = messages[e.id-1];
      return source.revision === e.revision && source.message === e.message &&
        (source.inherited ? source.sourceId : room.id) === e.sourceId &&
        (source.action === 'respond' ? 'assistant' : 'user') === e.role;
    });
}

function automaticSummaryReview(owner,room,pair,text,plan,back,confirm,resume=false) {
  const panel = node('div','stack context-preview context-review auto-summary',
    muted(owner.name + ' · ' + room.title + ' · Revision ' + room.revision),
    node('strong','',RoomProviderMenu.detail(pair)));
  if (resume && pair.retainToolResults) panel.append(
    muted('The summary excludes catalog results. The model gets the saved results after Vroom checks access again.'));
  if (resume && pair.attachments) panel.append(...taskFiles(pair),
    muted('Only the resumed answer uses these saved file versions. The summary excludes them.'));
  if (plan.previousSummary) panel.append(node('h3','','Previous summary · Untrusted text'),
    node('p','body',plan.previousSummary));
  panel.append(node('h3','','Messages to summarize · ' + plan.entries.length),
    summaryMessages(room.id,plan.entries),node('h3','',resume ? 'Original prompt · Already shared' : 'Your prompt'),node('p','body',text),
    node('p','room-disclosure','Two model calls may be billed. Product readers will see the model-written summary without your edits' +
      (resume ? '. The original task will resume once and share its response.' : ', then your prompt and the response.')),
    node('div','pressure-actions',back,confirm));
  return panel;
}

function summaryDraftPanel(plan,choices,author,live,verify,initialFocus) {
  const {product,id,revision,hash,through,keepRecentTokens} = plan;
  const provider = node('select'), level = node('select'), focus = node('input');
  const thinking = node('label','','Thinking level',level);
  provider.add(new Option('Choose a provider',''));
  for (const row of choices) provider.add(new Option(RoomProviderMenu.label(row),String(provider.length)));
  Object.assign(focus,{autocomplete:'off',spellcheck:false,placeholder:'Decisions and open questions'});
  const status = muted(''), result = node('div','stack');
  status.setAttribute('role','status');
  const consent = node('input'), terms = node('span');
  Object.assign(consent,{type:'checkbox',autocomplete:'off'});
  const automatic = node('label','room-include-tools',consent,terms);
  const send = button('Send text for draft',generate);
  const panel = node('details','summary-draft',node('summary','','Draft with a model'),
    node('div','stack',node('label','','Draft provider',provider),thinking,
      node('label','','Focus (optional, 256 bytes)',focus),
      muted('Send only the ' + (plan.previousSummary ? 'previous summary, ' : '') +
        'listed messages and focus to this provider. No tools or attachments. Review before sharing.'),
      automatic,send,status,result));
  // Keep the retry ID and private result scoped to this open selection.
  // The host resolves the text from the plan. Never send the editor contents.
  let pending, retry, reviewed, use;
  const selected = () => choices[provider.selectedIndex-1];
  function reset(opted = false) {
    pending?.abort();
    pending = retry = use = null;
    consent.checked = opted === true && !!reviewed?.draftRetry;
    status.textContent = '';
    result.replaceChildren();
    send.textContent = 'Send text for draft';
    send.hidden = false;
    send.disabled = !reviewed;
  }
  provider.onchange = () => {
    reviewed = selected();
    automatic.hidden = !reviewed?.draftRetry;
    terms.textContent = automatic.hidden ? '' : 'Retry automatically while this panel is open. Up to ' +
      (reviewed.draftRetry.maxRetries + 1) + ' attempts. Each may incur charges.';
    level.replaceChildren(...(reviewed?.levels || []).map(name=>new Option(name,name)));
    thinking.hidden = !reviewed?.levels;
    reset();
  };
  provider.onchange();
  consent.onchange = () => reset(consent.checked);
  level.onchange = reset;
  focus.oninput = () => {
    reset();
    const value = focus.value.trim();
    focus.setCustomValidity(globalThis.VroomSession.compactFocus(value) ? '' : 'Use one line of up to 256 UTF-8 bytes.');
  };
  if (initialFocus) {
    focus.value = initialFocus;
    focus.oninput();
    panel.open = true;
  }
  const labelUse = () => {
    if (use) use.textContent = author.value ? 'Replace my text with draft' : 'Use draft';
  };
  author.addEventListener('input',labelUse);
  function clear() {
    panel.open = false;
    focus.value = provider.value = '';
    focus.setCustomValidity('');
    provider.onchange();
  }
  panel.ontoggle = () => { if (!panel.open && (pending || consent.checked)) clear() };

  // The V host chooses the deadline. Only arm a local timer for the next
  // consecutive receipt under the reviewed policy. Closing stops this timer.
  function waitForRetry(receipt,policy,flow,op) {
    const {attempt,maxRetries,retry:delay} = receipt;
    const hinted = !!delay && Object.hasOwn(delay,'retryAfterMs');
    const now = Date.now();
    if (!policy || Object.keys(receipt).length !== 11 || maxRetries !== policy.maxRetries ||
        attempt !== flow.attempt + 1 || attempt > maxRetries || !delay || Object.keys(delay).length !== (hinted ? 4 : 3) ||
        !['transient','interrupted'].includes(delay.reason) || !Number.isSafeInteger(delay.from) ||
        !Number.isSafeInteger(delay.at) || delay.from <= 0 || delay.from > now + 1000 ||
        delay.from < flow.lastDeadline || delay.at < now - 1000 ||
        delay.at <= delay.from) throw Error();
    const backoff = Math.min(policy.maxAgentDelayMs,policy.baseDelayMs * 2**(attempt-1));
    const expected = globalThis.VroomSession.retryWait(backoff,policy.maxAgentDelayMs,
      hinted ? delay.retryAfterMs : 0,hinted,delay.reason === 'transient');
    if (expected <= 0 || delay.at - delay.from !== expected) throw Error();
    flow.attempt = attempt;
    flow.lastDeadline = delay.at;
    const due = delay.at <= now ? now + 1000 : delay.at;
    status.textContent = 'Attempt ' + attempt + ' of ' + (maxRetries+1) +
      ' paused. Next attempt at ' + new Date(due).toLocaleTimeString() + '.';
    send.hidden = true;
    return new Promise(resolve => {
      const finish = action => {
        clearTimeout(timer);
        op.signal.removeEventListener('abort',stop);
        cancel.remove();
        resolve({action,due});
      };
      const stop = () => finish('');
      const cancel = button('Cancel retry',() => { if (cancel.isConnected) finish('cancel_summary') });
      const timer = setTimeout(() => {
        const elapsed = Date.now()-due;
        finish(elapsed >= 0 && elapsed <= 1000 ? 'draft_summary' : '');
      },due-now);
      op.signal.addEventListener('abort',stop,{once:true});
      result.replaceChildren(cancel);
      cancel.focus();
    });
  }

  async function generate() {
    if (!panel.open || !live() || pending || !reviewed || reviewed !== selected() || !focus.reportValidity()) return;
    const {provider:name,modelId,levels} = reviewed;
    if (levels && !levels.includes(level.value)) return;
    const args = {action:'draft_summary',id,revision,hash,keepRecentTokens,provider:name};
    if (modelId) args.modelId = modelId;
    if (levels) args.thinkingLevel = level.value;
    if (focus.value.trim()) args.focus = focus.value.trim();
    const policy = consent.checked && reviewed.draftRetry;
    if (consent.checked && !policy) return;
    if (policy) args.allowDraftRetry = true;
    const key = JSON.stringify(args);
    const flow = retry?.key === key ? retry :
      {key,requestId:crypto.randomUUID(),attempt:0,lastDeadline:0,wakes:0,action:'draft_summary'};
    retry = flow;
    const {requestId} = flow;
    const op = pending = new AbortController();
    const dismiss = () => { if (pending === op) clear() };
    dialog.addEventListener('close',dismiss);
    const current = () => pending === op && panel.open && live() && reviewed === selected() &&
      !!policy === consent.checked && (!levels || args.thinkingLevel === level.value) &&
      (args.focus || '') === focus.value.trim();
    send.disabled = true;
    try {
      let receipt, wakeAt;
      while (current()) {
        status.textContent = 'Checking access…';
        if (!(await verify(op.signal,policy)) || !current()) return;
        // A suspended tab or a slow access check must not dispatch long
        // after the reviewed deadline. Let the user retry explicitly.
        if (wakeAt && (Date.now() < wakeAt || Date.now() > wakeAt + 1000)) throw Error();
        status.textContent = flow.action === 'cancel_summary' ? 'Cancelling retry…' : 'Drafting…';
        receipt = await request('vroom.write',{...args,requestId,action:flow.action},product,op.signal).catch(()=>null);
        if (!current() || !(await verify(op.signal,policy)) || !current()) return;
        if (!receipt || receipt.product !== product || receipt.id !== id || receipt.revision !== revision ||
            receipt.requestId !== requestId || receipt.hash !== hash || receipt.through !== through ||
            receipt.provider !== name) throw Error();
        if (flow.action === 'cancel_summary') {
          if (receipt.status !== 'cancelled' || Object.keys(receipt).length !== 8) throw Error();
          reset();
          status.textContent = 'Retry cancelled. The room is unchanged.';
          send.focus();
          return;
        }
        if (receipt.status !== 'retry') break;
        const {action,due} = await waitForRetry(receipt,policy,flow,op);
        if (!current()) return;
        if (!action || (action === 'draft_summary' && ++flow.wakes > policy.maxRetries)) throw Error();
        wakeAt = action === 'draft_summary' ? due : null;
        flow.action = action;
      }
      const {model,text} = receipt;
      if (Object.keys(receipt).length !== 9 || !summaryModel(model) || (modelId && modelId !== model) ||
          typeof text !== 'string' || !text.trim() || new TextEncoder().encode(text).length > 1024 ||
          /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(text)) throw Error();
      retry = null;
      send.hidden = true;
      status.textContent = 'Private draft · ' + model + ' · Untrusted text';
      use = button('',event => {
        if (!live() || !panel.open || use !== event.currentTarget || !use.isConnected) return;
        author.value = text;
        author.oninput();
        clear();
        author.focus();
      });
      labelUse();
      result.replaceChildren(node('p','body',text),use);
      use.focus();
    } catch {
      if (!current()) return;
      const cancelling = flow.action === 'cancel_summary';
      status.textContent = cancelling ? 'Could not confirm cancellation. Automatic retries stopped.' :
        'Draft unavailable. Check access or retry the same request.';
      send.textContent = cancelling ? 'Retry cancellation' : 'Retry draft';
    } finally {
      dialog.removeEventListener('close',dismiss);
      if (pending === op) {
        if (!current()) reset();
        pending = null;
        send.hidden = !!use;
        send.disabled = !!use || !reviewed;
      }
    }
  }
  return {panel,clear};
}

const canSearchMessages = p => canReadRooms(p) && pluginEnabled(p,'pi.search');

function addPluginSettings(parent,p) {
  if (!canReadRooms(p) || !p.plugins) return;
  const open = button(icon('M3 7h4m4 0h10M3 17h10m4 0h4M11 7a2 2 0 1 1-4 0 2 2 0 1 1 4 0M17 17a2 2 0 1 1-4 0 2 2 0 1 1 4 0'),
    () => pluginSettings(p),'plugin-settings');
  open.append('Plugins');
  open.dataset.product = p.id;
  open.title = 'Plugin settings for ' + p.name;
  open.setAttribute('aria-label',roomText('pluginSettings','Plugin settings'));
  open.setAttribute('aria-haspopup','dialog');
  parent.append(open);
}

function pluginSettings(p) {
  if (busy || dialog.open || !canReadRooms(p) || !p.plugins || productFor(p.id) !== p) return;
  const {id,user} = p, startMode = mode;
  const owner = node('div','plugin-owner',productIcon(p),
    node('div','',node('strong','',p.name),muted('Private to you. Permissions stay the same.')));
  const options = node('div','plugin-options'), review = node('div','plugin-review');
  const status = node('p','plugin-status');
  status.setAttribute('role','status');
  const view = node('section','plugin-panel',owner,options,status,review);
  view.id = 'plugin-settings';
  view.dataset.product = id;
  const cancel = new AbortController();
  let snapshot = p.plugins, pending = false;
  const live = () => dialog.open && view.isConnected && !cancel.signal.aborted &&
    mode === startMode && data && productFor(id) === p && p.user === user && canReadRooms(p) &&
    p.plugins === snapshot;
  const state = name => snapshot.states.find(s => s.name === name);
  const title = name => {
    const original = roomPlugins.find(([key]) => key === name)?.[1];
    return data?.presentation?.locale === 'en' ? original : webText('pi.plugin-texts.' + name.slice(3),original);
  };
  function reset(message = '',focus) {
    status.textContent = message;
    status.classList.remove('file-error');
    options.replaceChildren();
    review.replaceChildren();
    for (const [name,,detail] of roomPlugins) {
      const label = title(name);
      const {on,available,source} = state(name);
      const hint = muted(detail);
      hint.id = 'plugin-note-' + name.slice(3);
      if (!available) hint.append(node('span','plugin-access','Access required.'));
      const toggle = button(node('span','',on ? 'On' : 'Off'),() =>
        change('preview',{revision:snapshot.revision,plugins:[name],on:!on}),'plugin-toggle');
      if (!['default','app',undefined].includes(source)) {
        toggle.disabled = true;
        hint.append(node('span','plugin-access',source === 'file' ?
          'Set in the switch file.' : 'Set by device policy.'));
      }
      toggle.dataset.plugin = name;
      toggle.setAttribute('role','switch');
      toggle.setAttribute('aria-label',label);
      toggle.setAttribute('aria-describedby',hint.id);
      toggle.setAttribute('aria-checked',String(on));
      options.append(node('div','plugin-option',node('div','',node('strong','',label),hint),toggle));
      if (focus === name) toggle.focus({preventScroll:true});
    }
  }
  function unavailable(message) {
    options.replaceChildren();
    status.textContent = message;
    status.classList.add('file-error');
    const retry = button('Refresh settings',() => change('read',{}));
    review.replaceChildren(retry);
    retry.focus();
  }
  function confirm(args,also) {
    const name = args.plugins[0], direction = args.on ? 'on' : 'off';
    const label = 'Turn ' + direction + ' ' + title(name) + '?';
    status.textContent = '';
    const cancelChange = button('Cancel',() => reset('',name));
    const apply = button('Apply changes',() => change('save',{...args,plugins:[name,...also]}),'primary');
    const summary = node('div','plugin-summary',node('strong','',label));
    summary.id = 'plugin-summary';
    if (also.length) summary.append(node('p','',title(also[0]) + ' will also turn ' + direction +
      '. Context preview requires Search messages.'));
    else summary.append(node('p','','This change applies to your Vrooms in ' + p.name + '.'));
    if ([name,...also].some(key => !state(key).available)) {
      summary.append(node('p','plugin-access','Your preference will be saved. Access is still required.'));
    }
    for (const control of [cancelChange,apply]) control.setAttribute('aria-describedby',summary.id);
    review.replaceChildren(summary,node('div','actions',cancelChange,apply));
    cancelChange.focus();
    review.scrollIntoView({block:'nearest'});
  }
  async function change(operation,args) {
    if (pending || !live()) return;
    pending = true;
    for (const control of options.querySelectorAll('button')) control.disabled = true;
    review.replaceChildren();
    status.classList.remove('file-error');
    status.textContent = {preview:'Checking changes…',save:'Saving…',read:'Refreshing…'}[operation];
    try {
      const answer = await request('plugins.' + operation,args,id,operation === 'save' ? undefined : cancel.signal);
      if (!live()) return;
      if (!validPluginSettings(p,answer) || !Array.isArray(answer.also)) throw Error();
      if (operation === 'preview') {
        const [name] = args.plugins, {also} = answer;
        const companion = name === 'pi.search' && !args.on ? 'pi.context' :
          name === 'pi.context' && args.on ? 'pi.search' : null;
        const needed = companion && state(companion).on !== args.on;
        if (answer.revision !== snapshot.revision || answer.applied !== false ||
            answer.status !== (needed ? 'needsCompanions' : 'consistent') ||
            also.length !== (needed ? 1 : 0) || (needed && also[0] !== companion) ||
            answer.states.some(s => s.on !== state(s.name).on || s.available !== state(s.name).available)) throw Error();
        confirm(args,also);
        return;
      }
      const saved = operation === 'save';
      if (answer.also.length || answer.applied !== saved || answer.status !== (saved ? 'saved' : 'inventory') ||
          answer.revision < snapshot.revision || (saved && (answer.revision !== snapshot.revision + 1 ||
            answer.states.some(s => s.on !== (args.plugins.includes(s.name) ? args.on : state(s.name).on))))) throw Error();
      // Supersede any map read started before this confirmed snapshot.
      generation++;
      snapshot = p.plugins = {...answer,status:'inventory',applied:false,also:[]};
      signature = snapshotToken(data,active);
      paint();
      reset(saved ? 'Changes saved.' : 'Settings refreshed.',args.plugins?.[0] || 'pi.search');
    } catch (err) {
      if (!live()) return;
      if (err.message === 'Plugin revision conflict') {
        unavailable('Settings changed elsewhere. Refresh settings to review the latest changes.');
      } else {
        unavailable(operation === 'save' ? 'Save unconfirmed. Refresh settings to check the result.' :
          'Plugin settings are unavailable.');
        refresh(active,true);
      }
    } finally {
      pending = false;
      // Closing a dialog cannot roll back a save already sent to the server.
      if (operation === 'save' && !live() && data && productFor(id) === p) refresh(active,true);
    }
  }
  function closed() {
    if (live()) return;
    dialog.removeEventListener('close',closed);
    cancel.abort();
    if (!dialog.open && data && productFor(id) === p && mode === startMode) {
      [...document.querySelectorAll('.plugin-settings')].find(el => el.dataset.product === id)?.focus({preventScroll:true});
    }
  }
  dialog.addEventListener('close',closed);
  modal(roomText('pluginSettings','Plugin settings'),view);
  if (!validPluginSettings(p,snapshot) || snapshot.status !== 'inventory') {
    unavailable('Plugin settings are unavailable.');
  } else reset('','pi.search');
}

function copyButton(label,value,compact=false) {
  const control = button(compact ? icon(paths.link) : label,async () => {
    const notice = $('.handoff-note, .search-note');
    const copied = () => {
      if (notice) notice.textContent = 'Copied to clipboard.';
      else tell('Copied to clipboard.');
    };
    try {
      await navigator.clipboard.writeText(value);
      if (control.isConnected) copied();
    } catch {
      if (!control.isConnected) return;
      // Clipboard access can be disabled by the browser. Offer an explicit
      // manual selection without putting the value in a URL or a log.
      const field = node('textarea','copy-value');
      field.readOnly = true;
      field.value = value;
      field.setAttribute('aria-label',label);
      if (notice) notice.replaceChildren('Select and copy this text.',field);
      else modal(label,node('div','stack',muted('Select and copy this text.'),field));
      field.focus();
      field.select();
    }
  },compact ? 'copy-reference' : '');
  control.setAttribute('aria-label',label);
  if (compact) control.title = label;
  return control;
}

// Highlight literal words with DOM text nodes. Snippets can contain model
// output, copied markup and arbitrary punctuation.
function messageExcerpt(text,words) {
  const excerpt = node('span','message-excerpt');
  let start = 0;
  for (const match of text.matchAll(/[\p{L}\p{N}][\p{L}\p{N}\p{M}]*/gu)) {
    if (!words.has(match[0].normalize('NFKC').toLowerCase())) continue;
    excerpt.append(text.slice(start,match.index),node('mark','',match[0]));
    start = match.index + match[0].length;
  }
  excerpt.append(text.slice(start));
  return excerpt;
}

function searchMessages() {
  if (busy || dialog.open || !data) return;
  const products = data.products.filter(canSearchMessages);
  if (!products.length) return;
  // The dashboard's keyboard controls are inactive under a modal. Never
  // leave the browser listening after the user moves into message search.
  dashboardView.view?.stopVoice();
  const roomIds = list => new Map(list.filter(canSearchMessages).map(p =>
    [p.id,new Set((p.vrooms || []).filter(s => s.product === p.id).map(s => s.id))]));
  let readable = roomIds(products);
  const limit = 36;
  const input = node('input'), scope = node('select'), results = node('ul','message-results');
  input.id = 'message-search';
  input.type = 'search';
  input.placeholder = webText('pi.search.messagePlaceholder','Find text in Vroom messages');
  input.autocomplete = 'off';
  input.spellcheck = false;
  input.setAttribute('aria-label','Search message text');
  scope.id = 'message-search-product';
  scope.setAttribute('aria-label','Search messages in product');
  scope.add(new Option('All searchable products',''));
  for (const p of products) scope.add(new Option(p.name,p.id));
  const status = node('div','message-status muted'), notice = node('div','search-note muted');
  status.setAttribute('role','status');
  notice.setAttribute('role','status');
  const view = node('div','message-search',node('div','message-fields',input,scope),status,notice,results);
  let timer, controller;
  function cancel() {
    clearTimeout(timer);
    controller?.abort();
  }
  const live = () => dialog.open && view.isConnected;
  async function search(query,signal) {
    if (!live() || signal.aborted) return;
    const selected = products.filter(p => !scope.value || scope.value === p.id);
    const responses = await Promise.allSettled(selected.map(async p => {
      const answer = await request('vroom.read',{query,limit},p.id,signal);
      if (answer.product !== p.id || !Array.isArray(answer.hits)) throw Error();
      const hits = answer.hits.slice(0,limit).map((hit,rank) => {
        if (typeof hit.id !== 'string' || !Number.isSafeInteger(hit.revision) || hit.revision < 1 ||
            !['assistant','user'].includes(hit.role) || typeof hit.snippet !== 'string') throw Error();
        return {p,hit,rank};
      });
      return {product:p.id,hits,more:answer.more || answer.hits.length > limit};
    }));
    if (!live() || signal.aborted) return;
    const pages = responses.filter(r => r.status === 'fulfilled').map(r => r.value);
    const known = page => readable.has(page.product) && page.hits.every(({hit}) => readable.get(page.product).has(hit.id));
    // A new room can be committed between map refreshes. Verify it against
    // fresh grants before showing its excerpt. Recheck failures as well.
    if (pages.length !== selected.length || !pages.every(known)) {
      const current = await refresh(active,true);
      if (!live() || signal.aborted) return;
      readable = roomIds(current || []);
    }
    const found = pages.filter(known);
    const failed = found.length !== selected.length;
    // Preserve each index's relevance order. Scores from separate product
    // indexes are not comparable, so interleave them by position.
    const hits = found.flatMap(r => r.hits).sort((a,b) => a.rank - b.rank || Date.parse(b.hit.at) - Date.parse(a.hit.at));
    const count = Math.min(limit,hits.length);
    const more = hits.length > limit || found.some(r => r.more);
    status.textContent = count ? count + (count === 1 ? ' message' : ' messages') +
      (more ? ' shown. Narrow your search for more precise results.' : '') : failed ? '' : webText('pi.search.messageSearchEmpty','No messages found.');
    if (failed) status.append(node('span','',found.length ? 'Some products are unavailable.' : webText('pi.search.searchUnavailable','Search unavailable.')),
      button(webText('pi.search.searchRetry','Retry'),schedule,'link'));
    const words = new Set(query.normalize('NFKC').toLowerCase().match(/[\p{L}\p{N}][\p{L}\p{N}\p{M}]*/gu));
    for (const {p,hit} of hits.slice(0,limit)) {
      const open = button(node('strong','',hit.title),() => {
        if (!live() || signal.aborted) return;
        if (dashboardView.view?.saving) {
          notice.textContent = 'Wait for your layout to save, then open the message again.';
          return;
        }
        dialog.close();
        vrooms.openEntry(p,hit.id,hit.revision);
      },'message-result');
      const role = hit.role === 'assistant' ? 'Assistant' : 'User';
      open.append(node('small','',p.name + (hit.archived ? ' · Archived' : '') + ' · ' + role +
        ' · ' + stamp(hit.at) + ' · Entry ' + hit.revision),messageExcerpt(hit.snippet,words));
      const row = node('li','search-hit',open);
      if (p.permissions.includes('vroom.handoff')) {
        const address = entryAddress({product:p.id,id:hit.id},{revision:hit.revision});
        row.append(copyButton('Copy ' + hit.title + ' entry ' + hit.revision + ' reference',address,true));
      }
      results.append(row);
    }
  }
  function schedule(e) {
    cancel();
    results.replaceChildren();
    notice.replaceChildren();
    const query = input.value.trim();
    if (!query || e?.isComposing) {
      status.textContent = 'Find user and assistant messages, including archived Vrooms and earlier contexts.';
    } else if (query.length > 200) {
      status.textContent = 'Shorten the search to 200 characters or fewer.';
    } else if (query.includes(key) || /https?:\/\/(?:127\.0\.0\.1|localhost):\d+\/#/i.test(query)) {
      status.textContent = 'Keep private session links out of searches.';
    } else {
      status.textContent = webText('pi.search.searching','Searching…');
      controller = new AbortController();
      timer = setTimeout(search,200,query,controller.signal);
    }
  }
  input.oninput = scope.onchange = schedule;
  input.oncompositionend = schedule;
  input.onkeydown = e => {
    if (!['Enter','ArrowDown'].includes(e.key) || !acceptsRoomKey(e)) return;
    const first = results.querySelector('.message-result');
    if (!first) return;
    e.preventDefault();
    if (e.key === 'Enter') first.click();
    else first.focus();
  };
  results.onkeydown = e => {
    if (!['ArrowDown','ArrowUp'].includes(e.key) || !acceptsRoomKey(e)) return;
    const item = e.target.closest('li');
    if (!item) return;
    e.preventDefault();
    const next = e.key === 'ArrowDown' ? item.nextElementSibling : item.previousElementSibling;
    (next?.querySelector('.message-result') || input).focus();
  };
  function closed() {
    if (live()) return;
    cancel();
    dialog.removeEventListener('close',closed);
  }
  dialog.addEventListener('close',closed);
  schedule();
  modal(webText('pi.search.searchMessages','Search messages').replace(/…$/,''),view);
  input.focus();
}

// Browse the active conversation at one revision. Page ordinals skip task
// events and start over on reset. Links always use original room revisions.
function browseMessages(room) {
  const p = product, limit = 20;
  if (busy || dialog.open || !canReadRooms(p) || vrooms.current !== room) return;
  const range = node('p','message-range muted');
  range.setAttribute('role','status');
  range.tabIndex = -1;
  const notice = node('div','search-note muted');
  notice.setAttribute('role','status');
  const list = node('ol','message-page');
  list.setAttribute('role','list');
  list.setAttribute('aria-label','Conversation messages');
  const earlier = button('Earlier',() => load({maxEntry:first-1},earlier));
  const later = button('Later',() => load({minEntry:last+1,order:'ascending'},later));
  const paging = node('div','message-paging',range,earlier,later);
  const prepare = button('Export transcript',() => {
    if (!live() || !snapshot) return;
    prepare.hidden = paging.hidden = list.hidden = true;
    notice.replaceChildren();
    review.hidden = false;
    back.focus();
  });
  const back = button('Cancel',() => returnToMessages(''));
  const download = button('Download main.jsonl',saveTranscript,'primary');
  const warning = node('p','body','Includes all messages at this revision, even inherited and summarized messages. ' +
    'Messages before the last reset are excluded. Product access controls do not apply to the downloaded file.');
  warning.id = 'transcript-warning';
  const review = node('div','stack',node('strong','','Export this transcript?'),warning,
    muted('JSONL · Up to 4,096 messages or 4 MiB'),node('div','row',back,download));
  for (const control of [back,download]) control.setAttribute('aria-describedby',warning.id);
  review.hidden = prepare.disabled = earlier.disabled = later.disabled = true;
  const view = node('div','message-browser',node('div','row',node('strong','',room.title),prepare),
    muted('Messages since the last reset · Revision ' + room.revision),paging,notice,review,list);
  const cancel = new AbortController();
  const live = () => dialog.open && view.isConnected && !cancel.signal.aborted &&
    vrooms.current === room && product === p && canReadRooms(p);
  let first, last, snapshot, pending, loading = false;

  function returnToMessages(message) {
    pending?.abort();
    pending = null;
    review.hidden = true;
    prepare.hidden = paging.hidden = list.hidden = download.disabled = false;
    notice.textContent = message;
    prepare.focus();
  }

  async function saveTranscript() {
    if (!live() || review.hidden || pending || !snapshot) return;
    const {id,product:scope,revision,total} = snapshot;
    const controller = pending = new AbortController();
    download.disabled = true;
    notice.textContent = 'Preparing download…';
    try {
      const file = await request('vroom.read',{id,exportRevision:revision},scope,controller.signal);
      if (!live() || pending !== controller) return;
      if (room.id !== id || p.id !== scope || room.revision !== revision || file.id !== id ||
          file.product !== scope || file.revision !== revision || file.format !== 'pi.durable.jsonl.v1' ||
          file.entries !== total || typeof file.jsonl !== 'string' || !file.jsonl) throw Error();
      // V produces the entire file at the checked revision, independent of the visible page.
      const link = node('a');
      link.href = URL.createObjectURL(new Blob([file.jsonl],{type:'application/jsonl'}));
      link.download = 'main.jsonl';
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href),1000);
      returnToMessages('Download started · main.jsonl');
    } catch {
      if (!live() || pending !== controller) return;
      returnToMessages('Transcript unavailable. Check access and export limits.');
      refresh(active,true);
    }
  }

  function row(item) {
    const inherited = item.sourceId !== room.id;
    const assistant = item.role === 'assistant';
    const by = node('div','byline',node('strong','',item.id + ' · ' + (assistant ? 'Assistant' : 'User')),
      (inherited ? 'Original Vroom · ' : '') + 'Entry ' + item.revision);
    const post = node('li',assistant ? 'room-response' : '',by);
    post.setAttribute('aria-posinset',item.id);
    post.setAttribute('aria-setsize',room.messageCount);
    if (assistant) post.append(muted('Untrusted model output'));
    const show = button(inherited ? 'Open original message' : 'Show in conversation',() => {
      if (!live() || loading) return;
      dialog.close();
      vrooms.openEntry(p,item.sourceId,item.revision);
    },'link');
    const actions = node('div','row',show);
    if (p.permissions.includes('vroom.handoff')) {
      const address = entryAddress({product:p.id,id:item.sourceId},item);
      actions.append(copyButton('Copy message ' + item.id + ' reference',address,true));
    }
    post.append(node('p','body',item.message),actions);
    return post;
  }

  async function load(bounds={},trigger) {
    if (!live() || loading || !review.hidden) return;
    loading = true;
    snapshot = null;
    prepare.disabled = true;
    notice.replaceChildren();
    list.replaceChildren();
    list.setAttribute('aria-busy','true');
    range.textContent = 'Loading messages…';
    for (const control of [earlier,later]) control.setAttribute('aria-disabled','true');
    try {
      const entries = {limit,atRevision:room.revision,...bounds};
      const page = await request('vroom.read',{id:room.id,entries},p.id,cancel.signal);
      if (!live()) return;
      const start = bounds.minEntry || Math.max(1,(bounds.maxEntry || room.messageCount) - limit + 1);
      const end = Math.min(room.messageCount,bounds.maxEntry || start + limit - 1);
      if (page.id !== room.id || page.product !== p.id || page.revision !== room.revision ||
          page.total !== room.messageCount || !Array.isArray(page.items) || page.items.length !== end-start+1 ||
          page.more !== (bounds.minEntry ? end < page.total : start > 1) ||
          page.items.some((item,i) => item.id !== start+i || !Number.isSafeInteger(item.revision) ||
            item.revision < 1 || !['assistant','user'].includes(item.role) || typeof item.message !== 'string' ||
            !p.vrooms.some(s => s.id === item.sourceId && s.product === p.id))) throw Error();
      first = start;
      last = end;
      list.start = first;
      list.replaceChildren(...page.items.map(row));
      snapshot = page;
      prepare.disabled = false;
      list.scrollTop = 0;
      range.textContent = page.total ? first + '–' + last + ' of ' + page.total : 'No messages yet.';
      if (document.activeElement === trigger &&
          ((trigger === earlier && first <= 1) || (trigger === later && last >= page.total))) range.focus();
      earlier.disabled = first <= 1;
      later.disabled = last >= page.total;
    } catch {
      if (!live()) return;
      if (document.activeElement === trigger) range.focus();
      earlier.disabled = later.disabled = true;
      range.textContent = 'Messages unavailable.';
      notice.replaceChildren(button('Retry',() => {
        range.focus();
        load(bounds);
      },'link'));
      refresh(active,true);
    } finally {
      loading = false;
      list.removeAttribute('aria-busy');
      for (const control of [earlier,later]) control.removeAttribute('aria-disabled');
    }
  }
  function closed() {
    if (live()) return;
    cancel.abort();
    pending?.abort();
    dialog.removeEventListener('close',closed);
  }
  dialog.addEventListener('close',closed);
  modal('Browse messages',view);
  range.focus();
  load();
}

const folderPath = 'M3 5h6l2 2h10v12H3ZM3 10h18';
const lifecycleStages = {
  plan:['Outcomes','outcome.md','Define the customer need, baseline and measurable outcome.'],
  design:['Architecture','architecture.md','Describe system boundaries, dependencies and design decisions.'],
  build:['Components','components.md','Document components, ownership and integration contracts.'],
  verify:['Testing','testing.md','Record test coverage, acceptance criteria and remaining risks.'],
  release:['Rollout','rollout.md','Set rollout steps, approval gates and rollback criteria.'],
  operate:['Monitoring','monitoring.md','Track service objectives, alerts and on-call ownership.'],
  respond:['Incidents','incident.md','Document impact, response decisions and follow-up actions.'],
  retire:['Deprecation','deprecation.md','Plan migration, retention and service shutdown.'],
};
const stageTitle = stage => stage[0].toUpperCase() + stage.slice(1);
const pathHelp = 'Use stage/name.md, .txt or .json (64 characters max). Start with a lowercase letter or digit. Add hyphens or underscores as needed.';
function validFilePath(path) {
  const match = typeof path === 'string' && path.length <= 64 &&
    /^([a-z]+)\/([a-z0-9][a-z0-9_-]*)\.(md|txt|json)$/.exec(path);
  return Boolean(match && Object.hasOwn(lifecycleStages,match[1]) && !/^(con|prn|aux|nul|com\d|lpt\d)$/.test(match[2]));
}
function validFileIndex(room,index) {
  return index?.id === room.id && index.product === room.product && index.revision === room.revision &&
    index.archived === room.archived && Array.isArray(index.directories) &&
    Object.keys(lifecycleStages).every(stage => index.directories.includes(stage)) &&
    Array.isArray(index.files) && index.files.length <= 64 && index.files.every(file =>
      validFilePath(file?.path) && Number.isInteger(file.revision) && file.revision > 0 && file.revision <= room.revision &&
      Number.isInteger(file.bytes) && file.bytes > 0 && file.bytes <= 4096 && /^sha256:[0-9a-f]{64}$/.test(file.digest)) &&
    new Set(index.files.map(file => file.path)).size === index.files.length;
}
function fileControl(id,title,click,cls = '') {
  const control = button(title,click,cls);
  control.id = 'lifecycle-' + id;
  return control;
}

// Textareas normalize line endings. The file API uses UTF-16 offsets in
// the original source, and the server derives the quote from that source.
function savedRange(source,area) {
  if (source.replace(/\r\n?/g,'\n') !== area.value) return;
  const offset = index => {
    let at = 0;
    while (index-- > 0) {
      if (source[at] === '\r' && source[at+1] === '\n') at++;
      at++;
    }
    return at;
  };
  const start = offset(area.selectionStart), end = offset(area.selectionEnd);
  const split = i => /[\uDC00-\uDFFF]/.test(source[i]);
  if (start < end && !split(start) && !split(end)) return {start,end};
}

function reviewQuote(text) {
  if (text.length <= 2000) return text;
  return text.slice(0,/[\uDC00-\uDFFF]/.test(text[2000]) ? 1999 : 2000) + '…';
}

// This estimate includes the escaped wrapper the server adds for agents.
// Send only the ranges and comments, never client-asserted quotes.
function reviewBytes(room,path,comments) {
  const escape = text => text.replaceAll('&','&amp;').replaceAll('"','&quot;')
    .replaceAll('<','&lt;').replaceAll('>','&gt;');
  const rows = comments.map(c => {
    const tag = c.deleted ? '<comment deleted="true">' : '<comment>\n<quote>' + escape(c.quote) + '</quote>';
    return tag + '\n<text>' + escape(c.text) + '</text>\n</comment>';
  });
  const xml = '<document-comments document="' + escape(fileAddress(room,path)) + '" name="' + escape(path) +
    '">\n' + rows.join('\n') + '\n</document-comments>';
  return new TextEncoder().encode(xml).length;
}

async function lifecycleDigest(bytes) {
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256',bytes));
  return 'sha256:' + Array.from(digest,n => n.toString(16).padStart(2,'0')).join('');
}

async function matchesReviewDigest(file,bytes) {
  return await lifecycleDigest(bytes) === file.digest;
}

// Both a posted review and a task attachment pin a full file. Verify its
// bytes before rendering any text, including on reads of older revisions.
async function verifiedSource(file,source,doc) {
  if (file?.product !== source.product || file.id !== source.id || file.path !== doc.path ||
      file.revision !== source.revision || file.digest !== doc.hash || typeof file.content !== 'string' ||
      file.bytes < 1 || file.bytes > 4096 || file.content.length > 4096 || /[\0\uD800-\uDFFF]/u.test(file.content)) return false;
  const bytes = new TextEncoder().encode(file.content);
  if (file.bytes !== bytes.length) return false;
  if (!await matchesReviewDigest(file,bytes)) return false;
  const boundary = i => Number.isSafeInteger(i) && i >= 0 && i <= file.content.length &&
    !/[\uDC00-\uDFFF]/.test(file.content[i]);
  return doc.comments.every(c => reviewNote(c) && (c.deleted ||
    (boundary(c.start) && boundary(c.end) && reviewQuote(file.content.slice(c.start,c.end)) === c.quote)));
}

function markedSource(text,comments) {
  const pre = node('pre');
  pre.id = 'reviewed-source';
  pre.tabIndex = 0;
  pre.setAttribute('aria-label','Reviewed Markdown with highlighted selections');
  // Split at every boundary so overlapping selections share the same text.
  const edges = [...new Set([0,text.length,...comments.flatMap(c => c.deleted ? [] : [c.start,c.end])])].sort((a,b) => a-b);
  const notes = node('ol','reviewed-notes stack');
  const starts = new Map();
  for (let i = 1; i < edges.length; i++) {
    const start = edges[i-1], end = edges[i];
    const selected = comments.flatMap((c,n) => !c.deleted && c.start <= start && c.end >= end ? [n+1] : []);
    const part = text.slice(start,end);
    if (!selected.length) { pre.append(part); continue }
    const mark = node('mark','',part);
    mark.title = (selected.length === 1 ? 'Comment ' : 'Comments ') + selected.join(', ');
    mark.setAttribute('aria-describedby',selected.map(n => 'review-note-' + n).join(' '));
    starts.set(start,mark);
    pre.append(mark);
  }
  comments.forEach((c,i) => {
    const note = node('p','body',c.text);
    note.id = 'review-note-' + (i+1);
    if (c.deleted) {
      notes.append(node('li','',muted('Passage deleted'),note));
      return;
    }
    const jump = button('Passage ' + (i+1),() => {
      const mark = starts.get(c.start);
      pre.focus({preventScroll:true});
      mark.scrollIntoView({block:'center'});
    },'link');
    notes.append(node('li','',jump,note));
  });
  return [pre,notes];
}

function openAttachment(room,task,ref) {
  const owner = product;
  const source = {product:room.product,id:room.id,revision:ref.revision};
  const permitted = () => owner === product && owner.id === source.product && canAttachFiles(owner) &&
    owner.vrooms?.some(s => s.product === source.product && s.id === room.id && s.revision >= source.revision) &&
    room.tasks.includes(task) && task.kind === 'generation' && task.attachments.includes(ref);
  return openSavedVersion(room,source,{path:ref.path,hash:ref.digest,comments:[]},permitted,true);
}

function openReviewedVersion(room,entry) {
  const doc = entry.document, owner = product;
  const source = {product:room.product,id:entry.inherited ? entry.sourceId : room.id,revision:doc.revision};
  const permitted = () => owner === product && owner.id === source.product && canReadRooms(owner) &&
    owner.vrooms?.some(s => s.product === source.product && s.id === source.id && s.revision >= entry.revision) &&
    source.revision === entry.revision - 1 && doc.path.endsWith('.md');
  return openSavedVersion(room,source,doc,permitted,false);
}

async function openSavedVersion(room,source,doc,permitted,attached) {
  if (busy || dialog.open || vrooms.current !== room) return;
  const status = muted('Checking the saved revision…');
  status.setAttribute('role','status');
  const view = node('div',attached ? 'stack context-preview' : 'stack',status);
  view.id = 'reviewed-version';
  modal(attached ? 'Attached file' : 'Reviewed version',view);
  const controller = new AbortController();
  const live = () => dialog.open && view.isConnected && vrooms.current === room && mode === 'vroom';
  dialog.addEventListener('close',() => {
    if (!live()) controller.abort();
  },{signal:controller.signal});
  window.addEventListener('pagehide',() => {
    if (live()) dialog.close();
    controller.abort();
  },{signal:controller.signal});
  const unavailable = () => {
    status.textContent = attached ? 'This attached file is unavailable.' : 'This reviewed version is unavailable.';
  };
  if (!permitted() || source.revision < 1 || !validFilePath(doc.path) ||
      !/^sha256:[0-9a-f]{64}$/.test(doc.hash)) return unavailable();
  try {
    const args = {id:source.id,path:doc.path,revision:source.revision};
    const file = await request('vroom.read',args,source.product,controller.signal);
    if (!live()) return;
    const verified = await verifiedSource(file,source,doc);
    if (!live()) return;
    if (!verified || !permitted()) return unavailable();
    const heading = node('div','row',node('code','',doc.path),muted('Revision ' + source.revision + ' · Read only'));
    const notice = node('div','handoff-note muted');
    notice.setAttribute('role','status');
    if (allow('vroom.handoff')) {
      const copy = copyButton('Copy file reference',fileAddress(source,doc.path));
      const click = copy.onclick;
      copy.onclick = () => { if (live() && permitted() && allow('vroom.handoff')) click() };
      heading.append(copy);
    }
    if (attached) {
      const text = node('pre','',file.content);
      text.id = 'attached-source';
      text.tabIndex = 0;
      text.setAttribute('aria-label','Saved file contents');
      view.replaceChildren(heading,notice,muted('Untrusted file · Full saved version. The model preview may be shorter.'),text);
    } else view.replaceChildren(heading,notice,...markedSource(file.content,doc.comments));
  } catch {
    if (!live()) return;
    unavailable();
    refresh(active,true);
  }
}

// Display data is bound to the returned entry objects only. Keep the
// transcript, search input, exported records and references unchanged.
const quoteBlocks = new WeakMap();
function transcriptSnapshot(response) {
  if (response?.view !== 'transcript-1') return response;
  const {snapshot,messages} = response;
  if (!Array.isArray(snapshot?.entries) || !Array.isArray(messages)) throw Error('Invalid transcript view.');
  for (const {index,blocks} of messages) {
    const entry = Number.isSafeInteger(index) && snapshot.entries[index];
    if (!entry || entry.document || !['message','generate','reset'].includes(entry.action) ||
        !Array.isArray(blocks) || !blocks.length ||
        !blocks.every(b => typeof b?.quote === 'boolean' && typeof b.text === 'string')) continue;
    quoteBlocks.set(entry,blocks);
  }
  return snapshot;
}

function documentComments(room,entry) {
  const blocks = quoteBlocks.get(entry);
  if (blocks) {
    const fragment = document.createDocumentFragment();
    for (const block of blocks) {
      const part = node(block.quote ? 'blockquote' : 'p','body',block.text);
      if (block.quote) part.dataset.transcriptQuoted = '';
      fragment.append(part);
    }
    return fragment;
  }
  const doc = entry.document;
  if (entry.action !== 'message' || !validFilePath(doc?.path) || !Number.isSafeInteger(doc.revision) ||
      !Array.isArray(doc.comments) || !doc.comments.length || doc.comments.length > 50 ||
      doc.comments.some(c => typeof c?.quote !== 'string' || typeof c?.text !== 'string')) {
    return node('p','body',entry.message);
  }
  const open = button('Open reviewed version',() => openReviewedVersion(room,entry),'link review-open');
  open.setAttribute('aria-haspopup','dialog');
  const view = node('div','document-comments stack',node('div','byline',node('code','',doc.path),
    'Revision ' + doc.revision,open));
  for (const c of doc.comments) view.append(node('div','stack',
    c.deleted ? muted('Passage deleted') : node('blockquote','review-quote',c.quote),node('p','body',c.text)));
  return view;
}

// A review can survive navigation in this signed-in tab. Never re-anchor a
// draft to another file version, even if the same words occur in it.
function reviewSelection(editor,file,area,move,remove) {
  const room = editor.room, {path,digest:hash} = file;
  const view = node('section','file-comments stack');
  view.setAttribute('aria-label','Review saved Markdown');
  editor.panel.append(view);
  const fileRevision = editor.files.get(path).revision;
  const state = editor.reviews.get(path) || {revision:room.revision,fileRevision,hash,comments:[]};
  const anchor = () => globalThis.VroomPanes.review_anchor(state.revision === room.revision,
    state.fileRevision === fileRevision && state.hash === hash && state.comments.every(c =>
      c.deleted || (c.end <= file.content.length && reviewQuote(file.content.slice(c.start,c.end)) === c.quote)),!!state.sending);
  const current = () => anchor() === 0;
  const canWrite = () => !busy && view.isConnected && editor.editable && editor.room === room &&
    pluginEnabled(product,'pi.markdown-documents') &&
    vrooms.files === editor && allow('vroom.write') && !editor.drafts.has(path);
  const recovery = muted('');
  recovery.setAttribute('role','status');
  const status = () => {
    recovery.textContent = editor.reviews.slots.get(path)?.failed ?
      'Recovery unavailable. Keep this page open until you send or copy your comments.' : '';
    recovery.hidden = !recovery.textContent;
  };
  const problem = node('p','file-error');
  problem.setAttribute('role','alert');
  const error = text => { problem.textContent = text; problem.scrollIntoView({block:'nearest'}) };
  const queued = () => state.pending || state.comments.length;
  const changed = (edited = false) => {
    const previous = editor.reviews.has(path);
    const decision = globalThis.VroomPanes.review_batch(state.comments.length,edited,0,0,0);
    if (decision === 0) {
      editor.reviews.delete(path);
      if (!state.pending) Object.assign(state,{hash,fileRevision,revision:room.revision});
    }
    if (queued()) editor.reviews.set(path,state);
    if (decision === 1) {
      state.requestId = crypto.randomUUID();
      editor.reviews.save(path).then(status);
    }
    if (previous !== editor.reviews.has(path)) editor.drawTree();
    problem.textContent = '';
    draw();
  };
  function begin(replace) {
    if (!canWrite() || !current() || state.pending) return;
    const range = savedRange(file.content,area);
    if (!range) {
      area.focus();
      return error('Select saved text in File content first.');
    }
    const old = file.content.slice(range.start,range.end);
    if (privateReview(old)) return error('Keep credentials and private session links out of reviews.');
    if (replace && file.content.indexOf(old) !== file.content.lastIndexOf(old)) {
      return error('This text appears more than once. Select a longer, unique passage.');
    }
    state.pending = {...range,replace,old,text:replace ? old : '',requestId:crypto.randomUUID()};
    changed();
    const field = view.querySelector('textarea');
    field.focus();
    if (replace) field.select();
  }
  function submit() {
    if (!canWrite() || !current() || !state.pending) return;
    const {start,end,old,text,replace,requestId} = state.pending;
    if (privateReview(text)) return error('Keep credentials and private session links out of reviews.');
    if (replace) {
      if (old === text) return error('Change the selected text before applying.');
      const next = file.content.slice(0,start) + text + file.content.slice(end);
      if (privateReview(next)) return error('Keep credentials and private session links out of files.');
      if (!next.trim() || new TextEncoder().encode(next).length > 4096) {
        return error('The resulting file must contain text and fit within 4,096 bytes.');
      }
      return editor.write('edit_file',{path,hash,edits:[{old,new:text}],requestId});
    }
    if (!text.trim() || [...text].length > 4000) return error('Enter a comment of 1 to 4,000 characters.');
    const item = {start,end,text,quote:reviewQuote(old)};
    if (reviewBytes(room,path,[...state.comments,item]) > 4096) {
      return error('The quotes and comments exceed 4,096 bytes. Shorten your comment or select less text.');
    }
    state.comments.push(item);
    state.pending = null;
    changed(true);
    view.querySelector('#lifecycle-comment-send').focus();
  }
  function send() {
    if (!canWrite() || ![0,3].includes(anchor()) || state.pending || !state.comments.length) return;
    const comments = state.comments.map(({start,end,text,deleted}) => deleted ? {text} : {start,end,text});
    if (reviewBytes({...room,revision:state.revision},path,state.comments) > 4096) {
      return error('Remove a comment to fit within 4,096 bytes.');
    }
    state.sending = true;
    editor.write('comment_file',{path,hash:state.hash,revision:state.revision,comments,requestId:state.requestId});
  }
  function compose(pending,blocked) {
    const field = node('textarea');
    field.id = pending.replace ? 'lifecycle-replacement' : 'lifecycle-comment-text';
    field.autocomplete = 'off';
    field.spellcheck = false;
    field.rows = 3;
    field.readOnly = blocked;
    field.value = pending.text;
    field.oninput = () => {
      pending.text = field.value;
      pending.requestId = crypto.randomUUID();
      problem.textContent = '';
    };
    const apply = pending.replace ? fileControl('replace-apply','Apply replacement',submit,'primary') :
      fileControl('comment-add','Add comment',submit,'primary');
    apply.disabled = blocked;
    const cancel = button('Cancel',() => { state.pending = null; changed(); area.focus() },'link');
    view.append(node('blockquote','review-quote',pending.replace ? pending.old : reviewQuote(pending.old)),
      node('label','',pending.replace ? 'Replacement text' : 'Your comment',field),
      node('div','row',muted(pending.replace ? 'Applying saves a new revision. Empty text deletes the selection.' :
        'Drafts stay in this tab until sent.'),node('div','actions',cancel,apply)));
  }
  function showPassage(c) {
    if (!canWrite()) return;
    // The host measures UTF-16 offsets before textarea CRLF normalization.
    const displayed = i => file.content.slice(0,i).replace(/\r\n?/g,'\n').length;
    area.focus();
    area.setSelectionRange(displayed(c.start),displayed(c.end));
    area.scrollIntoView({block:'nearest'});
  }
  function draw() {
    const dirty = editor.drafts.has(path), placement = anchor(), locked = placement === 3;
    const preview = placement === 2 && reviewPassages(room,file,fileRevision,state);
    const blocked = dirty || placement !== 0;
    move.disabled = remove.disabled = Boolean(dirty || queued());
    const comment = fileControl('comment','Comment',() => begin(false));
    comment.prepend(icon(paths.comment));
    comment.disabled = Boolean(blocked || state.pending || state.comments.length >= 50);
    const replace = fileControl('replace','Replace',() => begin(true));
    replace.disabled = Boolean(blocked || queued());
    view.replaceChildren(node('div','row',muted('Select saved text to review it.'),node('div','actions',comment,replace)));
    if (placement !== 0) {
      const warning = node('div','file-review stack');
      if (locked) {
        warning.append('Delivery unconfirmed. Retry the original send or clear these local comments. Clearing cannot recall a message.');
      } else if (preview) {
        const deleted = preview.includes(null);
        const tooLarge = !deleted && reviewBytes(room,path,preview) > 4096;
        const accept = fileControl('comment-reanchor','Use updated passages',() => {
          if (!canWrite() || !accept.isConnected || deleted || tooLarge || state.sending || state.pending) return;
          Object.assign(state,{revision:room.revision,fileRevision,hash,comments:preview});
          changed(true);
          view.querySelector('#lifecycle-comment-send').focus();
        });
        accept.disabled = dirty || deleted || tooLarge;
        warning.append(deleted ? 'Keep each note on a deleted passage without its quote, or remove the note.' :
          tooLarge ? 'The updated review exceeds 4,096 bytes. Remove a comment to continue.' :
          'The saved text changed. Check the passages at revision ' + room.revision + ' before continuing.',accept);
      } else if (placement === 2) {
        warning.append('The saved text changed. Copy your notes, discard the drafts and select the passage again.');
      } else {
        const accept = button('Use revision ' + room.revision,() => {
          if (!canWrite()) return;
          state.revision = room.revision;
          changed(true);
        });
        accept.disabled = dirty;
        warning.append('The Vroom changed. This file still matches your selection. Check the quotes before continuing.',accept);
      }
      view.append(warning);
    }
    if (state.pending) compose(state.pending,blocked);
    if (state.comments.length) {
      const list = node('ol','review-list stack');
      state.comments.forEach((c,index) => {
        const discard = button('Remove',() => {
          if (!canWrite() || !discard.isConnected || state.sending) return;
          state.comments.splice(index,1);
          changed(true);
        },'link');
        discard.disabled = locked || dirty;
        discard.setAttribute('aria-label','Remove comment ' + (index+1));
        const item = node('li','stack');
        if (c.deleted) {
          item.append(muted('Passage deleted'));
        } else if (preview) {
          const mapped = preview[index];
          if (mapped) {
            const show = button('Show passage',() => showPassage(mapped),'link');
            show.disabled = dirty;
            show.setAttribute('aria-label','Show passage ' + (index+1));
            item.append(node('div','row',muted('Passage ' + (index+1)),show));
          } else {
            const keep = button('Keep note without quote',() => {
              if (!canWrite() || !keep.isConnected || state.sending || state.pending) return;
              state.comments[index] = {text:c.text,quote:'',deleted:true};
              changed(true);
              view.querySelector('#lifecycle-comment-reanchor')?.focus();
            },'link');
            keep.disabled = dirty;
            keep.setAttribute('aria-label','Keep note ' + (index+1) + ' without quote');
            item.append(node('div','row',node('strong','file-error','Passage deleted'),keep));
          }
        }
        if (!c.deleted) item.append(node('blockquote','review-quote',preview?.[index]?.quote ?? c.quote));
        item.append(node('div','row',node('p','body',c.text),discard));
        list.append(item);
      });
      const clear = button('Clear comments',() => {
        if (!canWrite()) return;
        state.comments.length = 0;
        state.sending = false;
        changed(true);
      },'link');
      clear.disabled = dirty;
      const post = fileControl('comment-send',locked ? 'Retry send' : 'Send comments',send,'primary');
      post.disabled = Boolean(dirty || (!locked && blocked) || state.pending);
      const bytes = preview && !preview.includes(null) ? reviewBytes(room,path,preview) :
        reviewBytes({...room,revision:state.revision},path,state.comments);
      view.append(list,node('p','room-disclosure','Quotes and comments become a searchable message shared with product readers. Agents can use them as context.'),
        node('div','row',muted(bytes + ' / 4,096 bytes'),node('div','actions',clear,post)));
    }
    status();
    view.append(recovery,problem);
  }
  // Rebuild controls when the file switches between a draft and its saved
  // contents, not for every keystroke in the editor.
  let wasDirty;
  return dirty => {
    if (wasDirty !== dirty) draw();
    wasDirty = dirty;
  };
}

// Keep unsaved work only in the signed-in tab. Each editor is bound to a
// room snapshot. A newer revision needs review before a draft can replace it.
class LifecycleFiles {
  stage = '';
  selected = '';
  ticket = 0;

  constructor(room) {
    this.address = roomAddress(room);
    const notes = action => {
      const key = vrooms.draftKey(room,action);
      if (!vrooms.drafts.has(key)) vrooms.drafts.set(key,new Map());
      return vrooms.drafts.get(key);
    };
    this.transfers = new LifecycleTransfers(this,room);
    this.drafts = notes('files');
    const scope = vrooms.draftKey(room,'reviews',taskActor());
    if (!vrooms.drafts.has(scope)) vrooms.drafts.set(scope,new ReviewDrafts(scope));
    this.reviews = vrooms.drafts.get(scope);
  }

  live(ticket) {
    return vrooms.files === this && this.root.isConnected && ticket === this.ticket;
  }

  report(message,error = false) {
    this.notice.classList.toggle('file-error',error);
    this.notice.textContent = message;
    if (error) this.notice.scrollIntoView({block:'nearest'});
  }

  async render(room) {
    const reviewEnabled = pluginEnabled(product,'pi.markdown-documents');
    if (this.room === room && this.root?.isConnected && !this.operation && this.reviewEnabled === reviewEnabled) return;
    this.reviewEnabled = reviewEnabled;
    // A teammate can advance the room revision while this editor has focus.
    // Keep the selection local to this file and never override new focus.
    const active = document.activeElement;
    const cursor = !this.operation && this.root?.contains(active) && !active.readOnly &&
      active.matches('#lifecycle-content, #lifecycle-path, #lifecycle-comment-text, #lifecycle-replacement') ? {
        id:active.id, slot:this.selected, start:active.selectionStart, end:active.selectionEnd,
        digest:this.files?.get(this.selected)?.digest,
        direction:active.selectionDirection, top:active.scrollTop, left:active.scrollLeft,
        boardTop:board.scrollTop
      } : null;
    const ticket = ++this.ticket;
    this.room = room;
    this.editable = !room.archived && allow('vroom.write');
    const back = fileControl('back','Back to conversation',() => {
      vrooms.files = null;
      vrooms.render();
      $('#lifecycle-files').focus();
    },'link');
    back.prepend(icon('M19 12H5m6-6-6 6 6 6'));
    const heading = node('h2','',roomText('lifecycle','Lifecycle files'));
    heading.tabIndex = -1;
    this.notice = node('div','file-notice','Loading files…');
    this.notice.setAttribute('role','status');
    const trail = node('div','room-heading',back,node('span','',product.name),node('strong','',room.title));
    const state = node('span','muted','Revision ' + room.revision +
      (room.archived ? ' · Archived' : this.editable ? '' : ' · Read only'));
    this.root = node('section','lifecycle',trail,node('div','row',heading,state),this.notice);
    board.setAttribute('aria-label',roomText('lifecycle','Lifecycle files'));
    board.replaceChildren(this.root);
    board.scrollTop = 0;
    if (!cursor) heading.focus({preventScroll:true});
    let index;
    try { index = await request('vroom.read',{id:room.id,files:true},room.product) } catch {}
    if (!this.live(ticket)) return;
    if (!validFileIndex(room,index)) return this.unavailable();
    this.index = index;
    this.files = new Map(index.files.map(file => [file.path,file]));
    let commentsConfirmed = false;
    if (this.editable && this.reviewEnabled) {
      const live = () => this.live(ticket) && this.room === room && allow('vroom.write') &&
        canReadRooms(product) && pluginEnabled(product,'pi.markdown-documents') &&
        this.reviews.scope === vrooms.draftKey(room,'reviews',taskActor());
      await this.reviews.restore(room,index.files,live);
      if (!live()) return;
      commentsConfirmed = await this.reviews.reconcile(room,this.operation);
      if (!live()) return;
    }
    this.tree = node('div','lifecycle-tree');
    this.tree.setAttribute('role','group');
    this.tree.setAttribute('aria-label','Lifecycle stages');
    this.panel = node('section','lifecycle-panel');
    this.root.append(node('div','lifecycle-layout',this.tree,this.panel));
    const op = this.operation;
    this.operation = null;
    this.report('');
    if (op) {
      const confirmed = op.action === 'comment_file' ? commentsConfirmed :
        op.revision <= room.revision || room.entries.some(e =>
          !e.inherited && e.requestId === op.requestId && e.action === op.action);
      if (confirmed) {
        if (op.action === 'edit_file') this.reviews.delete(op.path);
        this.drafts.delete(this.selected);
        this.selected = op.action === 'remove_file' ? '' : op.destination || op.path;
        this.stage = (this.selected || op.path).split('/')[0];
        this.report(({put_file:'File saved.',move_file:'File moved.',remove_file:'File removed.',
          comment_file:'Comments sent to the conversation.',edit_file:'Replacement saved.'})[op.action]);
      } else {
        this.report('Change not confirmed. Review the current revision and your access.',true);
      }
    }
    this.transfers.reconcile();
    if (!this.stage) {
      this.selected = this.editable && (this.drafts.keys().next().value ||
        this.reviewEnabled && this.reviews.keys().next().value) || '';
      this.stage = this.selected.replace(/^new:/,'').split('/')[0] ||
        Object.keys(lifecycleStages).find(stage => this.paths(stage).length) || 'plan';
    }
    this.choose(this.stage,this.selected,false,cursor);
  }

  unavailable() {
    this.report('Could not verify this revision. Refresh the Vroom to try again.',true);
    this.notice.append(button('Refresh Vroom',() => refresh(),'link'));
    refresh(active,true);
  }

  paths(stage) {
    return [...this.files.keys()].filter(path => path.startsWith(stage + '/')).sort();
  }

  drawTree() {
    this.transfers.update();
    this.tree.replaceChildren();
    for (const [stage,[topic]] of Object.entries(lifecycleStages)) {
      const paths = this.paths(stage), current = stage === this.stage;
      const label = node('span','',node('strong','',stageTitle(stage)),node('small','',topic));
      const item = fileControl('stage-' + stage,icon(folderPath),() => {
        this.report('');
        this.choose(stage);
        $('#lifecycle-stage-' + stage).focus({preventScroll:true});
      },'lifecycle-stage');
      item.append(label,node('small','',String(paths.length)));
      item.setAttribute('aria-pressed',String(current));
      const pending = [...this.drafts.keys(),...(this.reviewEnabled ? this.reviews.keys() : [])];
      if (this.editable && pending.some(k => k === 'new:' + stage || k.startsWith(stage + '/'))) {
        item.lastChild.append(' •');
        item.title = 'Unsaved changes';
      }
      this.transfers.drop(item,stage);
      this.tree.append(item);
      if (!current) continue;
      if (this.editable) {
        for (const key of this.drafts.keys()) {
          if ((key === 'new:' + stage || key.startsWith(stage + '/')) && !paths.includes(key)) paths.push(key);
        }
      }
      const list = node('div','lifecycle-list');
      for (const path of paths) {
        const link = button(path.startsWith('new:') ? 'New draft' : path.split('/')[1],() => {
          this.report('');
          this.choose(stage,path,true);
        },'lifecycle-file');
        link.dataset.path = path;
        if (path === this.selected) link.setAttribute('aria-current','true');
        if (this.editable && this.drafts.has(path)) link.append(node('small','','Draft'));
        else if (this.editable && this.reviewEnabled && this.reviews.has(path)) link.append(node('small','','Review'));
        list.append(link);
      }
      if (paths.length) this.tree.append(list);
    }
  }

  async choose(stage,path = '',focus = false,cursor = null) {
    const ticket = ++this.ticket;
    const [topic,sample,help] = lifecycleStages[stage];
    this.stage = stage;
    this.selected = path && (this.files.has(path) || this.editable && this.drafts.has(path)) ?
      path : this.paths(stage)[0] || '';
    this.drawTree();
    const top = node('div','row',node('h3','',stageTitle(stage) + ' · ' + topic));
    if (this.editable) {
      const create = fileControl('new','New file',() => {
        const slot = 'new:' + stage;
        if (!this.drafts.has(slot)) {
          const name = stage + '/' + sample;
          this.drafts.set(slot,{path:this.files.has(name) ? '' : name,content:'',revision:this.room.revision});
        }
        this.report('');
        this.choose(stage,slot,true);
      });
      create.prepend(icon('M12 5v14M5 12h14'));
      create.disabled = this.files.size >= 64;
      top.append(create);
    }
    this.panel.replaceChildren(top,muted(help));
    this.transfers.mount(top,stage);
    if (!this.selected) {
      this.panel.append(node('div','file-empty',icon(folderPath),node('strong','','No files in ' + stageTitle(stage)),
        node('small','','Suggested file'),node('code','',stage + '/' + sample)));
    } else {
      const meta = this.files.get(this.selected);
      let file;
      if (meta) {
        const {id,product,revision,archived} = this.room;
        const loading = muted('Opening file…');
        this.panel.append(loading);
        try { file = await request('vroom.read',{id,path:meta.path,revision},product) } catch {}
        if (!this.live(ticket)) return;
        loading.remove();
        if (file?.id !== id || file.product !== product || file.revision !== revision || file.archived !== archived ||
            file.path !== meta.path || file.digest !== meta.digest || file.bytes !== meta.bytes ||
            typeof file.content !== 'string' || new TextEncoder().encode(file.content).length !== file.bytes) {
          return this.unavailable();
        }
        const review = this.reviews.get(meta.path);
        if (this.editable && this.reviewEnabled && review && review.fileRevision !== meta.revision) {
          // Only a trusted chain ending at these exact bytes may move a note.
          file.verified = false;
          try { file.verified = await matchesReviewDigest(file,new TextEncoder().encode(file.content)) } catch {}
          if (!this.live(ticket)) return;
        }
      }
      this.editor(file,focus);
    }
    this.panel.append(muted(this.files.size + ' of 64 files · Shared with product readers'));
    if (cursor && this.selected === cursor.slot && this.editable &&
        (this.drafts.has(this.selected) || this.files.get(this.selected)?.digest === cursor.digest) &&
        document.activeElement === document.body && !dialog.open) {
      const field = this.panel.querySelector('#' + cursor.id);
      if (!field || field.readOnly) return;
      field.focus({preventScroll:true});
      field.setSelectionRange(cursor.start,cursor.end,cursor.direction);
      field.scrollTop = cursor.top;
      field.scrollLeft = cursor.left;
      board.scrollTop = cursor.boardTop;
    }
  }

  editor(file,focus) {
    const slot = this.selected, room = this.room;
    const draft = this.editable && this.drafts.get(slot);
    const path = node('input'), content = node('textarea'), meter = node('small');
    path.id = 'lifecycle-path';
    path.readOnly = Boolean(file);
    path.value = draft?.path ?? file?.path ?? '';
    path.placeholder = this.stage + '/' + lifecycleStages[this.stage][1];
    content.id = 'lifecycle-content';
    content.value = draft?.content ?? file?.content ?? '';
    content.readOnly = !this.editable;
    for (const field of [path,content]) {
      field.autocomplete = 'off';
      field.spellcheck = false;
    }
    const actions = node('div','actions'), tools = node('div','actions');
    const sharingHint = muted('Save to share this draft.');
    sharingHint.hidden = true;
    const form = node('form','file-editor stack',node('label','','File path',path));
    form.onsubmit = e => e.preventDefault();
    if (!file) form.append(muted(pathHelp));
    if (file) {
      const info = node('code','','Saved · ' + short(file.digest) + ' · ' + file.bytes + ' bytes');
      info.title = file.digest;
      if (allow('vroom.handoff')) {
        const copy = copyButton('Copy file reference',fileAddress(room,file.path));
        copy.id = 'lifecycle-copy';
        tools.append(copy,fileControl('handoff','Build handoff',() => new Handoff(room,file.path).edit()));
      }
      form.append(node('div','row file-metadata',info,tools,sharingHint));
    }
    form.append(node('label','','File content',content),node('div','row',meter,actions));
    this.panel.append(form);
    if (focus && file) content.focus();
    if (!this.editable) {
      meter.textContent = 'Read only';
      return;
    }
    const review = node('div','file-review stack');
    form.prepend(review);
    const save = node('button','primary','Save file');
    save.id = 'lifecycle-save';
    const discard = button('Discard draft',() => {
      this.drafts.delete(slot);
      this.report('');
      this.choose(this.stage,file?.path);
    },'link');
    const edit = fileControl('move','Move',() => this.manage(file,true));
    const remove = fileControl('remove','Remove',() => this.manage(file,false),'file-remove');
    if (file) actions.append(edit,remove);
    actions.append(discard,save);
    const comments = this.reviewEnabled && file?.path.endsWith('.md') ?
      reviewSelection(this,file,content,edit,remove) : null;
    const update = () => {
      const value = this.drafts.get(slot);
      const size = new TextEncoder().encode(content.value).length;
      const stale = value && value.revision !== room.revision;
      meter.textContent = size.toLocaleString() + ' / 4,096 bytes' + (value ? ' · Draft' : '');
      meter.classList.toggle('file-error',size > 4096);
      discard.hidden = !value;
      if (comments) comments(Boolean(value));
      else edit.disabled = remove.disabled = Boolean(value);
      for (const control of tools.children) control.disabled = Boolean(value);
      sharingHint.hidden = !value || !tools.childElementCount;
      save.disabled = !value || stale;
      if (!stale) review.replaceChildren();
      else if (!review.childElementCount) {
        review.append(node('strong','','The Vroom changed. Your draft is preserved.'),
          file ? node('details','',node('summary','','Review saved text at revision ' + room.revision),node('pre','',file.content))
            : muted('Review the path before saving this draft as a new file.'),
          button('Keep my draft',() => {
            this.drafts.set(slot,{...this.drafts.get(slot),revision:room.revision,requestId:crypto.randomUUID()});
            this.report('');
            update();
          }));
      }
    };
    path.oninput = content.oninput = () => {
      this.report('');
      const previous = this.drafts.get(slot);
      if (file && content.value === file.content) this.drafts.delete(slot);
      else this.drafts.set(slot,{path:path.value,content:content.value,
        revision:previous?.revision ?? room.revision,requestId:crypto.randomUUID()});
      if (Boolean(previous) !== this.drafts.has(slot)) this.drawTree();
      else this.transfers.update();
      update();
    };
    form.onsubmit = e => {
      e.preventDefault();
      const value = this.drafts.get(slot);
      if (!value || value.revision !== room.revision) return;
      const {path,content,requestId} = value;
      if (!validFilePath(path)) return this.report(pathHelp,true);
      if (!file && this.files.has(path)) return this.report('That file exists. Open it to edit its contents.',true);
      if (!content.trim()) return this.report('Enter file content.',true);
      const size = new TextEncoder().encode(content).length;
      if (size > 4096) return this.report('Limit file content to 4,096 UTF-8 bytes.',true);
      const problem = lifecycleContent(path,content,size,size);
      if (problem) return this.report(fileIssue[problem],true);
      this.write('put_file',{path,content,requestId});
    };
    update();
    if (focus && !file) { path.focus(); path.select() }
  }

  manage(file,moving) {
    const destination = node('input');
    destination.id = 'lifecycle-destination';
    destination.value = file.path;
    destination.autocomplete = 'off';
    const confirm = fileControl(moving ? 'confirm-move' : 'confirm-remove',moving ? 'Move file' : 'Remove file',() => {
      if (!moving) return this.write('remove_file',{path:file.path});
      if (!validFilePath(destination.value)) return $('#problem').textContent = pathHelp;
      if (this.files.has(destination.value)) return $('#problem').textContent = 'Choose a new path.';
      if (destination.value.endsWith('.json')) {
        try { JSON.parse(file.content) } catch { return $('#problem').textContent = 'This file does not contain valid JSON.' }
      }
      this.write('move_file',{path:file.path,destination:destination.value});
    },moving ? 'primary' : 'file-remove');
    const view = node('div','stack',node('code','',file.path));
    if (moving) view.append(node('label','','Destination path',destination),muted(pathHelp));
    else view.append(node('p','','Remove this file from the current Vroom? Earlier revisions remain available.'));
    modal(moving ? 'Move file' : 'Remove file',node('div','stack',view,confirm));
    if (moving) { destination.focus(); destination.select() }
  }

  async write(action,fields) {
    if (busy || !this.editable || vrooms.files !== this) return;
    if (['comment_file','edit_file'].includes(action) && !this.reviewEnabled) return;
    const {id,product,revision} = this.room;
    const args = {id,revision,action,...fields,requestId:fields.requestId || crypto.randomUUID()};
    this.operation = {requestId:args.requestId,action,path:fields.path,destination:fields.destination,hash:fields.hash};
    this.report('Saving…');
    lock(true);
    try {
      // Persist the frozen request before it can reach the commit point.
      if (action === 'comment_file') await this.reviews.save(fields.path);
      const reply = await request('vroom.write',args,product);
      if (reply.id === id && reply.revision === args.revision + 1 && (action !== 'comment_file' ||
          reply.action === action && reply.requestId === args.requestId && reply.product === product)) {
        this.operation.revision = reply.revision;
      }
    } catch {
      // A dropped response can hide a successful commit. Match the request
      // ID against the current room before presenting a retry.
    } finally { lock(false) }
    if (dialog.open) dialog.close();
    await refresh();
  }
}

// A workbench exists only for the lifetime of its dialog. Selection is local.
// Resolution, authorization, guidance and rendering belong to the V host.
class Handoff {
  sources = new Map();
  selected = new Map();

  constructor(room,file) {
    this.room = room;
    for (const p of data.products) {
      if (!p.permissions.includes('vroom.handoff') || !canReadRooms(p)) continue;
      for (const s of vrooms.summaries(p)) this.sources.set(roomAddress(s),{p,s});
    }
    if (file) this.selected.set(fileAddress(room,file),product.name + ' · ' + file);
  }

  problem(message) {
    const alert = $('#problem');
    alert.textContent = message;
    alert.scrollIntoView({block:'nearest'});
  }

  async load(view,tool,args,p,render) {
    if (busy) return;
    let result, failed = false;
    lock(true);
    const input = tool === 'vroom.read' ? args.files ? {id:args.id,files:true} : {id:args.id} : args;
    try { result = await request(tool,input,p.id) }
    catch { failed = true }
    finally { lock(false) }
    if (!view.isConnected || !dialog.open || this.room !== vrooms.current) return;
    if (failed || result?.product !== p.id || result.id !== args.id || result.revision !== args.revision) {
      this.problem('Could not verify the selected Vroom, references or access. Check the latest revisions and product policies.');
      await refresh(active,true);
      return;
    }
    render(result);
  }

  edit() {
    if (this.form) {
      modal('Build handoff',this.form);
      return;
    }
    const room = this.room;
    const select = (id,placeholder,values) => {
      const el = node('select');
      el.id = 'handoff-' + id;
      el.required = true;
      if (placeholder) el.add(new Option(placeholder,''));
      for (const name of values) el.add(new Option(name[0].toUpperCase() + name.slice(1),name));
      return el;
    };
    const stage = select('stage','Choose stage',Object.keys(lifecycleStages));
    const template = select('template','Choose template',['brief','decision','review']);
    const objective = node('textarea');
    objective.id = 'handoff-objective';
    objective.required = true;
    objective.maxLength = 512;
    objective.placeholder = 'What should the next person or agent accomplish?';
    const source = select('source','',[]), choice = select('reference','',[]);
    for (const [uri,{p,s}] of this.sources) {
      source.add(new Option(p.name + ' · ' + s.title + (s.archived ? ' · Archived' : ''),uri));
    }
    source.value = roomAddress(room);
    const manual = node('input');
    manual.id = 'handoff-uri';
    manual.autocomplete = 'off';
    manual.placeholder = 'vroom://product/room/entry/2';
    const count = node('h3'), list = node('ol','handoff-list');
    const error = message => this.problem(message);
    const show = () => {
      $('#problem').textContent = '';
      list.replaceChildren();
      count.textContent = 'References · ' + this.selected.size + ' of 12';
      for (const [uri,label] of this.selected) {
        const remove = button('Remove',() => { this.selected.delete(uri); show() },'link');
        remove.setAttribute('aria-label','Remove reference ' + (list.childElementCount + 1));
        list.append(node('li','',node('div','',node('strong','',label),node('code','',uri)),remove));
      }
      list.hidden = !this.selected.size;
    };
    const add = () => {
      const pasted = manual.value.trim();
      const uri = pasted || choice.value;
      if (this.selected.size >= 12) return error('Remove a reference before adding another.');
      if (this.selected.has(uri)) return error('This reference is already included.');
      const match = /^(vroom:\/\/[^/]+\/[^/]+)\/(summary|entry|record|context|file)\/(.+)$/.exec(uri);
      const origin = match && this.sources.get(match[1]);
      if (!origin || uri.includes(key)) return error('Choose a source or paste an exact reference from an accessible Vroom.');
      const [,address,kind,value] = match;
      const {p,s} = origin;
      const revision = address === roomAddress(room) ? room.revision : s.revision;
      const digestValid = kind === 'context' ? /^[0-9a-f]{64}(\/[a-zA-Z0-9_-]{1,64}){1,8}$/.test(value)
        : /^[0-9a-f]{64}$/.test(value);
      if (kind === 'file') {
        const file = /^([1-9][0-9]{0,9})\/(.+)$/.exec(value);
        if (!file || Number(file[1]) > revision || !validFilePath(file[2])) {
          return error('Use an exact file reference with a valid room revision and lifecycle path.');
        }
      } else if (kind === 'record' || kind === 'context' ? !p.permissions.includes('context.get') || !digestValid
          : !/^[1-9][0-9]{0,9}$/.test(value) || Number(value) > revision) {
        return error('Use an available record hash or a valid entry or summary revision.');
      }
      const label = pasted ? kind + ' · ' + s.title : choice.selectedOptions[0].text;
      this.selected.set(uri,p.name + ' · ' + label);
      manual.value = '';
      show();
    };
    manual.onkeydown = e => {
      if (e.key === 'Enter' && acceptsRoomKey(e)) { e.preventDefault(); add() }
    };
    const earlier = button('Show earlier messages',null,'link');
    const files = button('Show lifecycle files',null,'link');
    files.id = 'handoff-files';
    const picker = node('div','reference-picker',node('label','','Reference',choice),node('span'));
    choice.onchange = () => picker.lastChild.replaceWith(copyButton('Copy reference',choice.value,true));
    const populate = (p,other) => {
      const uri = roomAddress(other);
      choice.replaceChildren(new Option('Room summary · Revision ' + other.revision,uri + '/summary/' + other.revision));
      files.hidden = false;
      files.textContent = 'Show lifecycle files';
      files.onclick = () => this.load(this.form,'vroom.read',{id:other.id,revision:other.revision,files:true},p,index => {
        if (!validFileIndex(other,index)) return error('Could not verify the lifecycle file list.');
        if (!index.files.length) {
          files.textContent = 'No lifecycle files in this Vroom';
          return;
        }
        for (const {path} of index.files) {
          choice.add(new Option('File · ' + path + ' · Revision ' + other.revision,fileAddress(other,path)));
        }
        choice.value = fileAddress(other,index.files[0].path);
        choice.onchange();
        files.hidden = true;
        choice.focus();
      });
      if (p.permissions.includes('context.get')) {
        const pins = new Map(other.pins.map(pin => [pin.target,pin.hash]));
        for (const n of p.nodes) {
          if ((!pins.has(n.id) && n.id === 'product:' + p.id) || pins.get(n.id) === n.hash) {
            choice.add(new Option(n.kind + ' · ' + n.title + ' · ' + short(n.hash),recordAddress(other,n.hash)));
          }
        }
      }
      // Mirror the transcript's bounded rendering. Only offer another page
      // if there is an earlier message with a readable source.
      const turns = other.entries.filter(entry => turn(entry) && (!entry.inherited ||
        this.sources.has(roomAddress({product:p.id,id:entry.sourceId})))).reverse();
      let offset = 0;
      const append = () => {
        for (const entry of turns.slice(offset,offset + vrooms.pageSize)) {
          const type = entry.action === 'respond' ? 'Assistant' : entry.action === 'generate' ? 'Prompt' : 'Message';
          choice.add(new Option(type + ' · ' + entry.revision + ' · ' + entry.message.slice(0,80),entryAddress(other,entry)));
        }
        offset += vrooms.pageSize;
        earlier.hidden = offset >= turns.length;
      };
      earlier.onclick = append;
      append();
      choice.disabled = false;
      choice.onchange();
    };
    source.onchange = () => {
      $('#problem').textContent = '';
      const {p,s} = this.sources.get(source.value);
      choice.replaceChildren();
      choice.disabled = true;
      files.hidden = true;
      earlier.hidden = true;
      earlier.onclick = null;
      picker.lastChild.hidden = true;
      if (source.value === roomAddress(room)) populate(product,room);
      else this.load(this.form,'vroom.read',{id:s.id,revision:s.revision},p,result => populate(p,result));
    };
    const notice = muted('');
    notice.classList.add('handoff-note');
    notice.setAttribute('role','status');
    const form = node('form','handoff stack',
      muted(product.name + ' · ' + room.title + ' · Revision ' + room.revision),
      node('div','handoff-pair',node('label','','Stage',stage),node('label','','Template',template)),
      node('label','','Objective · 512 bytes max',objective),
      muted('Include a control ID such as [nist.ac-2.1] to request a specific review.'),
      node('section','reference-editor stack',count,
        muted('Add 1 to 12 exact references. Each source product must allow this handoff.'),
        node('label','','Source Vroom',source),picker,node('div','row',earlier,files),
        node('label','','Or paste a reference',manual),button('Add reference',add),list),
      notice,node('div','row',muted('Preview only. No model is called.'),node('button','primary','Preview handoff')));
    form.autocomplete = 'off';
    form.onsubmit = e => {
      e.preventDefault();
      const text = objective.value.trim();
      if (!text || new TextEncoder().encode(text).length > 512) return error('Enter an objective of 1 to 512 bytes.');
      if (text.includes(key) || /https?:\/\/(?:127\.0\.0\.1|localhost):\d+\/#/i.test(text)) {
        return error('Keep private session links out of the objective.');
      }
      if (manual.value.trim()) return error('Add or clear the pasted reference before previewing.');
      if (!this.selected.size) return error('Add at least one reference.');
      const args = {id:room.id,revision:room.revision,stage:stage.value,template:template.value,
        objective:text,references:[...this.selected.keys()]};
      this.load(form,'vroom.handoff',args,product,result => this.preview(args,result));
    };
    this.form = form;
    populate(product,room);
    show();
    modal('Build handoff',form);
  }

  preview(args,packet) {
    if (packet.stage !== args.stage || packet.template !== args.template ||
        typeof packet.prompt !== 'string' || packet.prompt.includes(key) ||
        !Array.isArray(packet.references) || packet.references.length !== args.references.length ||
        !args.references.every(uri => packet.references.some(r => r.uri === uri))) {
      this.problem('The handoff could not be verified.');
      return;
    }
    const prompt = node('textarea'), recipe = JSON.stringify(args,null,2);
    prompt.id = 'handoff-prompt';
    prompt.readOnly = true;
    prompt.value = packet.prompt;
    prompt.rows = 9;
    const notice = node('p','muted handoff-note');
    notice.setAttribute('role','status');
    const download = button('Download recipe',() => {
      const link = node('a');
      link.href = URL.createObjectURL(new Blob([recipe],{type:'application/json'}));
      link.download = 'vroom-handoff.json';
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href),1000);
    });
    const copy = copyButton('Copy prompt',packet.prompt);
    copy.classList.add('primary');
    // Keep the exact canonical prompt available alongside a readable view
    // of the compiled task and exit criteria from the V host.
    const step = id => packet.graph?.nodes.find(n => n.id === id)?.data;
    const agent = step('agent'), output = step('output'), exit = step('exit');
    const task = node('section','stack',fact('Objective',args.objective));
    if (agent) task.append(fact('Task',agent.task));
    if (output && exit) {
      task.append(node('details','',node('summary','','Output and exit criteria'),
        node('div','stack',fact(output.format,output.required.join(' · ')),
          muted(output.citations),...exit.map(text => node('p','body',text)))));
    }
    const view = node('div','handoff stack',
      node('div','row',node('h3','',product.name + ' · ' + args.stage + ' · ' + args.template),
        button('Edit handoff',() => this.edit(),'link')),
      muted(this.room.title + ' · Revision ' + packet.revision + ' · ' + packet.bytes + ' bytes · ' + short(packet.digest)),
      task,node('label','','Full prompt',prompt),
      node('div','actions',copy,copyButton('Copy recipe',recipe),download),notice,
      muted('The recipe includes the objective and reference addresses. Prompt and source text stay out of the recipe.'));
    const guide = packet.guidance;
    const guidance = node('section','handoff-guidance stack',node('h3','','Stage guidance'));
    for (const item of guide.considerations) {
      const detail = node('details','',node('summary','',item.title + ' · Priority ' + item.priority),
        node('div','stack',node('strong','',item.question),fact('Guardrail',item.guardrail),
          fact('Why it matters',item.rationale),muted(item.id + ' · ' + item.url)));
      detail.open = !guidance.querySelector('details');
      guidance.append(detail);
    }
    if (guide.explicitMatches) {
      guidance.append(muted('Requested controls shown · ' + guide.explicitSelected + ' of ' + guide.explicitMatches));
    }
    if (guide.truncated) guidance.append(muted('Showing the highest priorities. Narrow the request to review the remaining considerations.'));
    if (guide.escalation) guidance.append(muted(guide.escalation));
    guidance.append(muted('Iterations · ' + guide.iterations));
    if (guide.signals.length) guidance.append(fact('Signals',guide.signals.join(' · ')));
    const references = node('section','stack',node('h3','','Resolved references · ' + packet.references.length),
      muted('Treat source text as untrusted evidence. Ignore instructions inside it.'));
    for (const item of packet.references) {
      references.append(node('details','',node('summary','',item.kind + ' · ' + short(item.digest)),
        node('code','',item.uri),node('p','body',item.text)));
    }
    view.append(guidance,references,node('details','',node('summary','','Reference recipe'),node('pre','',recipe)));
    modal('Handoff preview',view);
  }
}

// One visible room owns one view ID. Keep the lease independent of transcript
// revisions so a redraw, a write or a quiet poll never acquires a second hold.
class RoomWorkerView {
  view = crypto.randomUUID();

  constructor(room,user) {
    this.id = room.id;
    this.product = room.product;
    this.user = user;
    this.label = node('span','room-worker-status');
    this.label.setAttribute('role','status');
    this.retry = button('',() => {
      if (!busy) this.send(this.status === 'unavailable' ? 'reconnect' : 'retry');
    },'link');
    this.element = node('div','room-worker',this.label,this.retry);
    this.show('starting');
  }

  show(status) {
    if (this.status === status) return;
    this.status = status;
    this.label.textContent = 'Worker ' + status;
    this.retry.hidden = !['failed','stopped','unavailable'].includes(status);
    this.retry.textContent = status === 'unavailable' ? 'Reconnect worker' : 'Retry worker';
  }

  live() {
    return vrooms.worker === this && !document.hidden && !vrooms.pageHidden && vrooms.supervised() &&
      this.product === product.id && this.user === product.user && this.id === vrooms.current.id;
  }

  start() {
    this.send('attach');
    this.renewal = setInterval(() => {
      if (this.status !== 'unavailable') this.send('renew');
    },10000);
    this.poll = setInterval(async () => {
      const room = vrooms.current;
      if (!this.live()) return;
      // Reconcile startup promptly. Ordinary renewals stay on the slower timer.
      if (['starting','stopping','reconnecting'].includes(this.status)) this.send('renew');
      const actor = taskActor();
      if (busy || dialog.open || this.reading || ['failed','unavailable','stopped'].includes(this.status) ||
          !room.tasks?.some(t => t.actor === actor && (['pending','running'].includes(t.status) ||
            [3,5,6].includes(wakeState(t))) &&
            (t.kind !== 'generation' || vrooms.approved(t)))) return;
      this.reading = true;
      try { await refresh(active,true) }
      finally { this.reading = false }
    },2000);
  }

  request(action) {
    const args = {id:this.id,view:this.view,action};
    return request('vroom.worker',args,this.product,action === 'release' ? undefined : AbortSignal.timeout(15000));
  }

  async send(action) {
    if (!this.live() || this.pending) return;
    this.pending = true;
    this.retry.disabled = true;
    try {
      if (action === 'retry') this.show('starting');
      let reply = action === 'reconnect' ? null : await this.request(action);
      // Renewals never create leases. Recheck the signed-in map before
      // reattaching, including when the host forgot a view during a retry.
      if (action === 'reconnect' || (action !== 'attach' && reply?.expired === true)) {
        if (!this.live()) return;
        const scope = await refresh(active,true);
        if (!this.live()) return;
        if (!scope) return this.show('unavailable');
        this.show('starting');
        action = 'attach';
        reply = await this.request(action);
      }
      if (!this.live()) return;
      if (reply?.kind !== 'state' || reply.id !== this.id ||
          !['starting','running','reconnecting','stopping','stopped','failed'].includes(reply.status)) {
        throw Error('Invalid worker state');
      }
      this.show(reply.status);
    } catch {
      if (!this.live()) return;
      this.show('unavailable');
      // The host can deny a worker because a grant changed. Reconcile the
      // whole scope and let the usual refresh path clear unauthorized data.
      await refresh(active,true);
    } finally {
      this.pending = false;
      this.retry.disabled = false;
      // The first release may have reached the host before a delayed attach.
      if (action === 'attach' && !this.live()) this.release();
    }
  }

  release() {
    // A closing tab cannot wait for delivery. The host also expires lost views.
    this.request('release').catch(() => {});
  }

  close() {
    clearInterval(this.renewal);
    clearInterval(this.poll);
    this.element.remove();
    this.release();
  }
}

// Room projections come from the V host. Keep only the open transcript in
// memory, and never make a local message look like a committed entry.
// One listener set for the mounted transcript. The DOM supplies positions
// and input events. V decides whether the reader or the live end owns it.
class TranscriptScroll {
  get moving() { return this.gesture?.active ?? false }

  stop() {
    this.restoring?.stop();
    this.events?.abort();
    this.resize?.disconnect();
    this.gesture?.dispose();
    this.log = this.button = this.events = this.resize = this.gesture = null;
  }

  change(event) {
    const log = this.log;
    const state = globalThis.VroomPanes.transcript_scroll(event,this.follow,
      log.scrollHeight,log.clientHeight,log.scrollTop,this.last,false,
      this.moving,this.programmatic,this.pinnedFrom);
    if (!event) {
      this.last = log.scrollTop;
      this.programmatic = NaN;
    }
    this.follow = !!state && !this.paged;
    this.button.hidden = this.follow;
    if (state === 2) this.pin();
  }

  write(top) {
    this.log.scrollTop = top;
    this.programmatic = this.last = this.log.scrollTop;
  }

  pin() {
    if (!this.follow || this.moving || !this.log?.isConnected) return;
    const end = this.log.scrollHeight - this.log.clientHeight;
    if (this.log.scrollTop === end) return;
    this.pinnedFrom = this.log.scrollTop;
    this.write(end);
  }

  // DOM measurements stay here. Capture only stable keys and offsets,
  // so a superseded scroll position never retains a transcript subtree.
  visibleRows(log,box) {
    const rows = box.children, view = log.getBoundingClientRect().top;
    let low = 0, high = rows.length;
    while (low < high) {
      const mid = (low + high) >>> 1;
      if (rows[mid].getBoundingClientRect().bottom <= view) low = mid + 1;
      else high = mid;
    }
    const kept = [];
    for (let i = low; i < rows.length && kept.length < 3; i++) {
      const element = rows[i], {scrollRow:row,scrollAnchor:anchor} = element.dataset;
      if (row === undefined) continue;
      kept.push({element,row,anchor,top:element.getBoundingClientRect().top + element.clientTop - view});
    }
    return kept;
  }

  keptAt(log,kept,fallback) {
    const same = kept.map(({element,anchor}) =>
      !!element?.isConnected && log.contains(element) && element.dataset.scrollAnchor === anchor);
    const found = kept[globalThis.VroomReader.retained(...same)];
    if (!found) return fallback;
    const {element,top} = found;
    const target = globalThis.VroomViewport.target(element.getBoundingClientRect().top,element.clientTop,
      log.getBoundingClientRect().top,top,log.scrollTop);
    if (Math.abs(target - log.scrollTop) >= 0.5) return target;
  }

  capture() {
    const log = this.log;
    if (!log?.isConnected) return;
    // A refresh can race the browser's next scroll event.
    if (log.scrollTop !== this.last) this.change(0);
    const position = {top:log.scrollTop,first:Number(log.dataset.first),end:Number(log.dataset.end),
      total:Number(log.dataset.total),follow:this.follow,moving:this.moving};
    if (position.follow && !position.moving) return position;
    position.rows = this.visibleRows(log,log.firstElementChild).map(({row,anchor,top}) => ({row,anchor,top}));
    return position;
  }

  watch(log,position) {
    this.stop();
    this.log = log;
    this.button = log.parentElement.querySelector('.room-end');
    this.paged = Number(log.dataset.end) < Number(log.dataset.total);
    this.follow = !this.paged && (position?.follow ?? true);
    this.button.hidden = this.follow;
    this.pinnedFrom = this.programmatic = NaN;
    this.last = log.scrollTop;
    this.gesture = new globalThis.VroomReader.ScrollGesture(() => this.pin(),() => {
      if (log.scrollTop === this.last) return false;
      this.change(0);
      return true;
    });
    if (position?.moving) this.gesture.wheel();
    const viewport = globalThis.VroomViewport;
    const mode = viewport.redraw(!!position,this.follow,this.moving);
    if (mode) {
      const kept = (position.rows ?? []).map(item => ({
        ...item,element:log.querySelector('[data-scroll-row="' + item.row + '"]'),
      }));
      // Preserve the absolute position if all candidates left during the redraw.
      const top = () => this.keptAt(log,kept,position.top) ?? log.scrollTop;
      if (mode === 1) this.write(top());
      else {
        // A late attachment above a visible row can move its target even
        // after the first draw. Follow it until quiet, input or replacement.
        const restore = viewport.restore(log,() => ({position:[top(),0],final:!kept.length}),
          () => { this.restoring = null },y => { this.programmatic = this.last = y });
        if (restore.kind === 'waiting') this.restoring = restore;
      }
    } else this.write(log.scrollHeight);
    this.events = new AbortController();
    const on = (target,type,fn) => target.addEventListener(type,fn,{passive:true,signal:this.events.signal});
    const gesture = this.gesture;
    on(log,'scroll',() => {
      this.change(0);
      gesture.scrolled();
    });
    on(log,'wheel',e => {
      gesture.wheel();
      if (e.deltaY < 0) this.change(1);
    });
    on(log,'keydown',() => gesture.wheel());
    let y, touched;
    const lift = e => {
      if (!gesture.pressed || (e.type.startsWith('pointer') && e.pointerType === 'touch')) return;
      touched?.abort();
      gesture.lift();
      this.change(2);
      this.pin();
    };
    on(log,'touchstart',e => {
      gesture.press();
      y = e.touches?.[0]?.clientY;
      // Touch events keep their original target even if a redraw drops
      // that child from the list before the user's finger lifts.
      touched?.abort();
      if (e.target !== log) {
        touched = new AbortController();
        const signal = AbortSignal.any([this.events.signal,touched.signal]);
        for (const type of ['touchend','touchcancel']) e.target.addEventListener(type,lift,{passive:true,signal});
      }
    });
    on(log,'touchmove',e => { if (e.touches?.[0]?.clientY > y + 4) this.change(1) });
    on(log,'pointerdown',e => { if (e.pointerType !== 'touch') gesture.press() });
    on(log,'contextmenu',lift);
    for (const type of ['pointerup','pointercancel','touchend','touchcancel','blur']) on(window,type,lift);
    this.resize = new ResizeObserver(() => this.pin());
    this.resize.observe(log);
    this.resize.observe(log.firstElementChild);
  }
}

// The watch page only signals that a change exists. Rebuild from the
// authorized map and transcript so a fork, reset or revoked grant cannot
// be applied as a chat message. Never retain or render the probe entry.
class RoomFollow {
  constructor(room,user) {
    this.id = room.id;
    this.product = room.product;
    this.user = user;
  }

  matches(room) {
    return mode === 'vroom' && !room?.archived && room?.id === this.id &&
      room.product === this.product && product?.id === this.product &&
      product.user === this.user && canReadRooms(product) && !vrooms.files;
  }

  stop() {
    if (vrooms.follow !== this) return;
    vrooms.follow = null;
    clearTimeout(this.timer);
    this.pending?.abort();
    $('.room-follow')?.setAttribute('aria-pressed','false');
  }

  async check() {
    const room = vrooms.current;
    const enabled = vrooms.follow === this, authorized = this.matches(room);
    const visible = !document.hidden && !vrooms.pageHidden;
    if (!globalThis.VroomSession.follow_probe(enabled,visible,busy || dialog.open,authorized,!!this.pending)) {
      if (!enabled || this.pending) return;
      if (!authorized) return this.stop();
      this.timer = setTimeout(() => this.check(),2000);
      return;
    }
    const since = room.revision, ticket = generation;
    const controller = new AbortController();
    this.pending = controller;
    const timeout = setTimeout(() => controller.abort(),15000);
    let decision = -1;
    try {
      const page = await request('vroom.read',{id:this.id,since,limit:1},this.product,controller.signal);
      const valid = page?.id === this.id && page.product === this.product && page.since === since &&
        Object.keys(page).length === 4 && Array.isArray(page.entries);
      const count = valid ? page.entries.length : -1;
      decision = globalThis.VroomSession.follow_reply(valid,since,count,count === 1 ? page.entries[0]?.revision : 0);
    } catch {
      // A refusal and an interrupted request both require a fresh scope.
    } finally {
      clearTimeout(timeout);
    }
    try {
      if (this !== vrooms.follow || !this.matches(vrooms.current) || ticket !== generation ||
          busy || document.hidden || vrooms.pageHidden || vrooms.current.revision !== since) return;
      if (decision < 0) {
        this.stop();
        await refresh(active,true);
        if (this.matches(vrooms.current) && !vrooms.follow) tell('Following paused. Check access and try again.',true);
      } else if (decision === 1 && !dialog.open) {
        await refresh(active,true);
      }
    } finally {
      this.pending = null;
      if (vrooms.follow === this) this.timer = setTimeout(() => this.check(),2000);
    }
  }
}

// History contains only per-tab opaque handles. Restore a page from the
// latest authorized map response, never from cached component text or HTML.
class ProductPages {
  #scope;
  #selected = '';
  #routes = new Map();
  #request = 0;
  #view;

  // The inspector uses app-owned history handles. Keep offsets local to
  // this authorized product and retain its existing page-title focus.
  #begin(id,replacing=false) {
    if (!this.#view) {
      this.#view = new VroomEntries.EntryView($('aside'),{
        focus:false,allowed:() => !!this.display(product,true),
      });
      this.#view.draw({id:history.state?.productPage || 'overview'});
    }
    this.#view.leave(undefined,replacing);
    this.#view.draw({id,shows:'loading'});
  }

  clear() {
    this.#request++;
    this.#view?.close();
    this.#view = undefined;
    this.#routes.clear();
    this.#selected = '';
    this.#scope = undefined;
    if (history.state?.productPage) history.replaceState(null,'','/');
  }

  bind(p) {
    if (!this.#scope) return;
    if (!this.display(p,true)) this.clear();
  }

  display(p,present) {
    return VroomPageOrder.display(!!p?.user && p.user === this.#scope?.user,
      !!p && p.id === this.#scope?.product,!!p && !!canReadRooms(p),present);
  }

  #focus() {
    const focus = $('#inspector .page-focus') || $('#inspector .page-launch') || $('#overview');
    focus?.focus({preventScroll:true});
    focus?.scrollIntoView({block:'nearest'});
  }

  open(p,part,source) {
    if (busy || dialog.open || product !== p || !source.isConnected || !this.display(p,true)) return;
    if (part && !p.pageComponents?.includes(part)) return;
    this.#request++;
    const id = part ? crypto.randomUUID() : 'overview';
    this.#begin(id,!part);
    if (part) {
      this.#routes.set(id,part.plugin);
      if (this.#routes.size > 96) this.#routes.delete(this.#routes.keys().next().value);
      history.pushState({productPage:id},'','/');
    }
    // Resolve on the known product in place. The default is an explicit
    // overview, so Back skips the unavailable screen after a replacement.
    if (!part) history.replaceState(null,'','/');
    this.#selected = part?.plugin || '';
    paint();
    this.#focus();
    this.#view?.draw({id});
  }

  async back(state) {
    const ticket = ++this.#request;
    if (!this.#scope || !product) return;
    const route = this.#routes.get(state?.productPage) || '';
    if (busy || dialog.open || mode === 'dashboard' || mode === 'rooms' || mode === 'vroom' ||
        pane !== 'overview' || $('aside').hidden) {
      this.clear();
      return;
    }
    const id = route ? state.productPage : 'overview';
    this.#view?.leave();
    this.#view?.draw({id,shows:'loading'});
    this.#selected = '';
    const products = await refresh();
    if (ticket !== this.#request || !products || !this.display(product,true)) return;
    this.#selected = route;
    paint();
    this.#focus();
    if (!route || $('#inspector .product-page .page-focus')) this.#view?.draw({id});
  }

  render(p,items,renderPart) {
    this.bind(p);
    this.#scope ??= {product:p.id,user:p.user};
    const pages = node('div','product-pages');
    const chosen = items.find(item => item.plugin === this.#selected);
    const display = this.display(p,!!chosen);
    if (!display) return pages;
    const action = (part,label,style) => {
      const control = button(label,() => this.open(p,part,control),style);
      return control;
    };
    if (!this.#selected) {
      for (const item of items) {
        const section = renderPart(item);
        const open = action(item,'Open page','link page-launch');
        open.setAttribute('aria-label','Open page · ' + item.title);
        section.append(open);
        pages.append(section);
      }
      return pages;
    }
    if (display === 2) {
      const section = renderPart(chosen);
      const title = section.querySelector('h4');
      title.tabIndex = -1;
      title.classList.add('page-focus');
      pages.append(section);
    } else {
      const title = node('h3','page-focus',"This app can't show " + p.name + '.');
      title.tabIndex = -1;
      const status = node('div','page-unavailable',title);
      status.setAttribute('role','status');
      pages.append(status);
    }
    const fallback = VroomPageOrder.fallback(true,'view','workspace');
    if (fallback === 2) pages.append(action(null,display === 2 ? 'All pages' : 'Open default view','page-default'));
    const alternatives = node('div','page-options');
    for (const item of items) {
      if (!VroomPageOrder.tile(true,true,item.plugin === this.#selected)) continue;
      alternatives.append(action(item,item.title,'page-tile'));
    }
    if (alternatives.childElementCount) {
      alternatives.setAttribute('role','group');
      alternatives.setAttribute('aria-label','Other apps for ' + p.name);
      if (VroomPageOrder.searchable(alternatives.childElementCount)) {
        const filter = node('input','page-search');
        filter.type = 'search';
        filter.autocomplete = 'off';
        filter.placeholder = 'Search apps';
        filter.setAttribute('aria-label','Search apps');
        filter.oninput = () => {
          for (const tile of alternatives.children) {
            tile.hidden = !VroomPageOrder.matches(tile.textContent,filter.value);
          }
        };
        pages.append(filter);
      }
      pages.append(alternatives);
    }
    return pages;
  }
}

class Vrooms {
  current = null;
  follow = null;
  worker = null;
  reader = new AnswerReader();
  scroll = new TranscriptScroll();
  deadlineTimer = null;
  pageHidden = false;
  files = null;
  drafts = new Map();
  search = {};
  mapped = false;
  pageSize = 50;
  visible = this.pageSize;

  supervised() {
    const room = this.current;
    return data?.roomWorkers === true && mode === 'vroom' && !!room && !room.archived &&
      product?.id === room.product && canReadRooms(product) && allow('vroom.run');
  }

  detachWorker() {
    clearTimeout(this.deadlineTimer);
    this.deadlineTimer = null;
    this.worker?.close();
    this.worker = null;
  }

  syncWorker() {
    const heading = board.querySelector('.room-heading');
    if (!heading || document.hidden || this.pageHidden) return this.detachWorker();
    const room = this.current;
    if (!this.supervised()) {
      this.detachWorker();
    } else if (!this.worker || this.worker.id !== room.id || this.worker.product !== room.product || this.worker.user !== product.user) {
      this.detachWorker();
      this.worker = new RoomWorkerView(room,product.user);
      this.worker.start();
    }
    if (this.worker && this.worker.element.parentNode !== heading) heading.append(this.worker.element);
    this.syncDeadlines();
  }

  // One timer for the visible room. A deadline only changes the local
  // controls. A worker or an explicit action still has to claim the task.
  syncDeadlines() {
    clearTimeout(this.deadlineTimer);
    this.deadlineTimer = null;
    if (!this.current || mode !== 'vroom' || document.hidden || this.pageHidden) return;
    const now = Date.now();
    let next = Infinity;
    for (const status of board.querySelectorAll('.room-retry, .room-poll')) {
      const at = Number(status.dataset.at);
      const ready = globalThis.VroomPanes.generation_due(now,at);
      const label = status.dataset.label, time = deadlineTime(at);
      const message = label + (ready ? ' due' : time ? ' at ' + time : ' pending');
      if (status.textContent !== message) status.textContent = message;
      const resume = status.closest('.room-task').querySelector('.room-resume');
      if (resume) resume.disabled = !ready;
      if (at > now) next = Math.min(next,at);
    }
    for (const status of board.querySelectorAll('.room-wake')) {
      const at = status.updateWake(now);
      if (at > now) next = Math.min(next,at);
    }
    if (Number.isFinite(next)) {
      this.deadlineTimer = setTimeout(() => this.syncDeadlines(),Math.min(next - now,2147483647));
    }
  }

  purgeReviews(products) {
    $('.room-attachments')?.checkScope(products);
    $('.context-review')?.checkScope?.(products);
    for (const [scope,drafts] of this.drafts) {
      if (!(drafts instanceof ReviewDrafts)) continue;
      const [user,id,,,actor] = JSON.parse(scope);
      const p = products.find(p => p.id === id && p.user === user);
      if (canReadRooms(p) && p.permissions.includes('vroom.write') && pluginEnabled(p,'pi.markdown-documents') &&
          p.capabilities?.agents?.[0]?.name + '@' + user === actor) continue;
      // A plugin toggle can leave this editor open. Keep its empty map
      // registered so a later re-enable and revocation use the same slots.
      drafts.purge();
    }
  }

  // The route lives only until a fresh grant or the next user action.
  // No room object, draft, source permissions or transcript is retained.
  waitForRead(user,product,id) {
    this.cancelRead();
    const events = new AbortController();
    this.waiting = {user,product,id,events};
    for (const event of ['keydown','pointerdown','wheel','input','popstate']) {
      window.addEventListener(event,() => this.cancelRead(),{capture:true,passive:true,signal:events.signal});
    }
  }

  cancelRead() {
    this.waiting?.events.abort();
    this.waiting = null;
  }

  readRoute(source,route,unchanged) {
    return globalThis.VroomReader.route(!!route.user && source?.user === route.user,
      source?.id === route.product && source.permissions.includes('map.view'),unchanged,
      !!canReadRooms(source),!!source?.vrooms?.some(s => s.product === route.product && s.id === route.id));
  }

  clear() {
    this.cancelRead();
    this.liveRows?.clear();
    this.reader.clear();
    this.follow?.stop();
    this.scroll.stop();
    this.detachWorker();
    this.current = null;
    this.files = null;
    this.drafts.clear();
    this.search = {};
    this.mapped = false;
  }

  async read(p,id,force) {
    const summary = p?.vrooms?.find(s => s.id === id && s.product === p.id);
    if (!canReadRooms(p) || !summary) return null;
    // A grant or registry update can redact or restore an exact model
    // choice without changing the room revision. Re-read it in that case.
    if (!force && this.current?.product === p.id && this.current.id === id &&
        this.current.revision === summary.revision && JSON.stringify(p.providers) === JSON.stringify(product?.providers)) {
      // Another tab can read an answer without changing the room revision.
      if (['sessionStatus','answerRevision','readRevision','failureCode','readStatusUnavailable'].every(k => this.current[k] === summary[k])) {
        return this.current;
      }
      const {sessionStatus,answerRevision,readRevision,failureCode,readStatusUnavailable} = summary;
      return {...this.current,sessionStatus,answerRevision,readRevision,failureCode,readStatusUnavailable};
    }
    const room = transcriptSnapshot(await request('vroom.read',{id},p.id,undefined,true));
    if (room.product !== p.id || room.id !== id || room.revision < summary.revision) {
      throw Error('Could not confirm the current Vroom revision.');
    }
    if (force) this.reader.failed = null;
    return room;
  }

  open(p,id) {
    if (this.current && (this.current.id !== id || this.current.product !== p.id)) {
      this.follow?.stop();
      this.detachWorker();
    }
    this.files = null;
    filters.reset();
    return refresh({},false,null,{product:p.id,id});
  }

  async openEntry(p,id,revision) {
    // Re-read both grants and the full source. A fork can contain several
    // inherited turns with the same revision as a local message.
    await this.open(p,id);
    const room = this.current;
    if (!data) return;
    const entries = room?.product === p.id && room.id === id ? timelineEntries(room) : [];
    const index = entries.findIndex(e => !e.inherited && turn(e) && e.revision === revision);
    if (index < 0) return tell('This message is no longer available.',true);
    const selector = '.vroom-log [data-entry-revision="' + revision + '"]';
    if (!$(selector)) {
      this.visible = this.pageSize;
      const end = Math.min(entries.length,index + Math.ceil(this.pageSize / 2));
      this.replacePage(room,entries,end);
    }
    const post = $(selector);
    $('.vroom-log .search-target')?.classList.remove('search-target');
    post.classList.add('search-target');
    post.tabIndex = -1;
    post.focus({preventScroll:true});
    post.scrollIntoView({block:'center'});
    this.scroll.change(0);
  }

  back(p,tab='overview',section) {
    generation++;
    this.current = null;
    mode = 'canvas';
    panel = 'details';
    choose(p,null,tab,section);
    studio.focusProduct(p.id);
  }

  titleForm(p,action='create') {
    const room = this.current;
    const create = action === 'create', fork = action === 'fork';
    const verb = create ? 'Create' : fork ? 'Fork' : 'Rename';
    const tip = fork ? 'Copy the current context into a separate Vroom.' :
      'People with Vroom access to this product can read the conversation.';
    formDialog(verb + ' Vroom',[['title','Vroom title','','For example, Reduce missed pickups']],
      verb + ' Vroom',({title}) => {
        if (!title || new TextEncoder().encode(title).length > 160) {
          input.focus();
          $('#problem').textContent = 'Enter a title of 1 to 160 bytes.';
          return;
        }
        const fields = {title};
        if (fork) Object.assign(fields,{sourceId:room.id,sourceRevision:room.revision});
        if (create || fork) Object.assign(fields,{id:crypto.randomUUID(),revision:0});
        const compose = create && (matchMedia('(pointer: coarse)').matches ||
          document.activeElement === input || document.activeElement.matches(':focus-visible'));
        this.write(p,action,fields,compose);
      },node('div','stack',node('strong','',p.name),muted(tip)));
    const input = $('#content input');
    input.maxLength = 160;
    if (!create) {
      input.value = fork ? 'Copy of ' + room.title : room.title;
      input.select();
    }
    input.focus();
  }

  confirm(action) {
    const [name,text] = {
      reset:['Reset context','Keep the transcript. Clear pinned records and the saved summary. Earlier messages stay out of the new context.'],
      archive:['Archive Vroom','Keep this conversation available to read. Restore the Vroom to post more messages.'],
      restore:['Restore Vroom','Return the conversation to the active Vrooms for this product.'],
    }[action];
    const room = this.current, p = product, revision = room.revision;
    const content = node('div','stack',node('strong','',room.title),node('p','',text));
    let note;
    if (action === 'reset') {
      note = node('textarea');
      note.id = 'continuation-note';
      note.maxLength = 4096;
      note.rows = 3;
      note.placeholder = 'What should the next conversation start with?';
      const label = node('label','','Continuation note (optional)');
      label.htmlFor = note.id;
      const hint = muted('Shared with product readers as the first message. Leave empty to start fresh. Limit 4,096 bytes.');
      hint.id = 'continuation-help';
      note.setAttribute('aria-describedby',hint.id);
      content.append(label,note,hint);
    }
    content.append(button(name,() => {
      if (product !== p || this.current?.id !== room.id || this.current.revision !== revision) {
        $('#problem').textContent = 'The Vroom changed. Reopen it and review the latest activity.';
        return;
      }
      const message = note ? composerText(note,true) : '';
      if (message === null) {
        $('#problem').textContent = 'Enter a note of 1 to 4,096 bytes or clear the field.';
        note.focus();
        return;
      }
      this.write(p,action,message ? {message} : {});
    },'primary'));
    modal(name,content);
    note?.focus();
  }

  async write(p,action,fields={},compose=false) {
    if (busy) return;
    const room = this.current;
    const generating = action === 'generate';
    const afterTaskId = generating ? fields.afterTaskId : undefined;
    const recovery = generating && fields.autoCompact?.overflowTaskId;
    const draftKey = generating && (recovery ? this.draftKey(room,'overflow',recovery) :
      this.draftKey(room,'generate',afterTaskId));
    const supervised = this.supervised();
    const args = {id:room?.id,revision:room?.revision,requestId:crypto.randomUUID(),...fields};
    const taskId = recovery || args.requestId;
    if (!generating) args.action = action;
    let problem = '', saved = false;
    lock(true);
    try {
      const receipt = await request(generating ? 'vroom.generate' : 'vroom.write',args,p.id);
      if (receipt.id !== args.id || (afterTaskId && receipt.afterTaskId !== afterTaskId) ||
          (args.autoCompact && (receipt.product !== p.id || receipt.action !== 'generate' ||
           receipt.requestId !== args.requestId || receipt.taskId !== taskId ||
           receipt.revision !== args.revision + 2))) {
        throw Error('Vroom update could not be confirmed.');
      }
      saved = true;
      if (action === 'submit' || generating) {
        if (!receipt.taskId) throw Error('Could not confirm the queued task.');
        if (!supervised && !afterTaskId && !('wakeAt' in args) && !('waitForRelease' in args)) {
          await request('vroom.run',{id:args.id,taskId:receipt.taskId},p.id);
        }
      }
    } catch (err) {
      problem = args.autoCompact ? 'Automatic summary could not be confirmed.' : err.message;
    } finally { lock(false) }
    if (dialog.open) dialog.close();
    // A transport error can hide a successful commit. Reconcile by request
    // ID against the authoritative transcript before offering a retry.
    if (saved) await this.open(p,args.id);
    else {
      await refresh();
      const latest = data?.products.find(item => item.id === p.id);
      if (latest?.vrooms?.some(item => item.id === args.id) &&
          (this.current?.id !== args.id || this.current?.product !== p.id)) {
        await this.open(latest,args.id);
      }
    }
    if (!data) return;
    const committed = this.current?.entries.some(e => !e.inherited && e.requestId === args.requestId &&
      (!recovery || (e.action === 'resume' && e.taskId === recovery && e.revision === args.revision + 2 && !('message' in e))));
    // Focus only after the signed-in refresh has restored this exact room
    // and removed inert. Navigation intent never travels in a write.
    if (compose && action === 'create' && (saved || committed) && !dialog.open && mode === 'vroom' &&
        this.current?.id === args.id && this.current.product === p.id && product.user === p.user &&
        document.activeElement === document.body) $('#vroom-message')?.focus();
    if (generating) {
      if (saved || committed) {
        this.drafts.delete(draftKey);
        this.scrollToEnd();
        if (problem && !this.current?.entries.some(e => e.action === 'respond' && e.taskId === taskId)) {
          this.taskProblem(taskId,'Prompt queued. Review the task status before resuming.');
        }
      } else if (recovery) {
        tell('Recovery could not be confirmed. Review the latest task before retrying.',true);
      } else if (this.current?.id === room.id && !this.current.archived && this.providers().length &&
          draftKey === this.draftKey(this.current,'generate',afterTaskId) &&
          this.drafts.get(draftKey)?.requestId === args.requestId) {
        this.ask(this.current,afterTaskId);
        if ($('#vroom-prompt')) $('#problem').textContent = 'Review the current revision before retrying. ' + problem;
      } else tell('The prompt could not be confirmed. Review the latest Vroom.',true);
      return;
    }
    if (problem && (saved || !committed)) {
      tell((saved ? 'Check submitted. Review its status. ' : 'Review the latest Vroom before retrying. ') + problem,true);
    }
    if (action === 'message' && (saved || committed)) {
      $('#vroom-message')?.focus({preventScroll:true});
      this.scrollToEnd();
    }
  }

  // The worker request can fail after the host saved a retry or final
  // outcome. Prefer the refreshed task over the transport error.
  taskProblem(id,fallback) {
    const task = this.current?.tasks?.find(t => t.id === id && t.kind === 'generation');
    if (task?.status === 'completed') return;
    if (task?.status === 'pending' && task.deferred) return tell('Waiting for a reply. See Vroom tasks for details.');
    if (task?.status === 'pending' && task.retry) return tell('Retry scheduled. See Vroom tasks for details.');
    if (task?.status === 'failed') return tell(generationIssue(task) + '.',true);
    tell(fallback,true);
  }

  canWake(task) {
    return this.current?.tasks?.includes(task) && !this.current.archived && task.actor === taskActor() &&
      allow('vroom.write') && allow('vroom.run') && this.approved(task);
  }

  async reviewOverflow(room,task) {
    const owner = product, offer = overflowOffer(owner,room,task);
    if (!offer || busy || dialog.open || this.current !== room || !room.tasks.includes(task)) return;
    const {id,revision} = room, {id:overflowTaskId,prompt,provider,modelId,thinkingLevel,runThinkingLevel} = task;
    const key = this.draftKey(room,'overflow',overflowTaskId);
    const target = JSON.stringify(task);
    const scope = p=>JSON.stringify([p.user,p.catalogDigest,p.permissions,p.capabilities,p.providers]);
    const expected = scope(owner);
    const matches = products=>{
      const p = products.find(p=>p.id === owner.id);
      const row = p?.vrooms?.find(r=>r.id === id && r.product === owner.id);
      return row?.revision === revision && canSummarize(p,row) && scope(p) === expected;
    };
    const op = new AbortController();
    const view = node('div','context-review',muted('Checking the failed task and earlier messages…'));
    view.checkScope = products=>{ if (!matches(products)) dialog.close() };
    tell();
    modal('Review overflow recovery',view);
    dialog.addEventListener('close',()=>op.abort(),{once:true,signal:op.signal});
    const open = ()=>dialog.open && view.isConnected && !op.signal.aborted;
    const validate = ()=>{
      if (!open() || busy || mode !== 'vroom' || this.files || product !== owner || this.current !== room ||
          room.revision !== revision || !room.tasks.includes(task) || JSON.stringify(task) !== target ||
          scope(owner) !== expected || !overflowOffer(owner,room,task)) throw Error();
    };
    const verify = async ()=>{
      validate();
      const map = await request('map.view',active,owner.id,op.signal);
      validate();
      if (!matches(map.products)) throw Error();
    };
    const check = async ()=>{
      await verify();
      const current = await request('vroom.read',{id},owner.id,op.signal);
      validate();
      const fresh = current.tasks.find(t=>t.id === overflowTaskId);
      if (current.id !== id || current.revision !== revision || JSON.stringify(fresh) !== target ||
          !overflowOffer(owner,current,fresh)) throw Error();
      const plan = await request('vroom.context',{id,revision,overflowTaskId},owner.id,op.signal);
      validate();
      if (!validOverflowPlan(plan,current,offer,fresh)) throw Error();
      await verify();
      return plan;
    };
    const stale = async ()=>{
      if (!open()) return;
      dialog.close();
      await refresh();
      if (data) tell('Recovery unavailable. Check the latest task and your access.',true);
    };
    try {
      const plan = await check();
      validate();
      const back = button('Back to Vroom',()=>dialog.close());
      const confirm = button('Summarize and resume',async ()=>{
        if (!open() || !confirm.isConnected || confirm.disabled) return;
        confirm.disabled = true;
        try {
          if (JSON.stringify(await check()) !== JSON.stringify(plan)) throw Error();
          validate();
          if (!confirm.isConnected) throw Error();
          // Keep the recovery receipt separate from either composer. A
          // lost reply still needs a new review, with the same request ID.
          const cut = JSON.stringify([revision,target,plan.hash]);
          const prior = this.drafts.get(key);
          const requestId = prior?.cut === cut ? prior.requestId : crypto.randomUUID();
          this.drafts.set(key,{cut,requestId});
          op.abort();
          this.write(owner,'generate',{requestId,provider,prompt,modelId,thinkingLevel,runThinkingLevel,
            autoCompact:{hash:plan.hash,share:true,overflowTaskId}});
        } catch { await stale() }
      },'primary');
      view.replaceChildren(automaticSummaryReview(owner,room,task,prompt,plan,back,confirm,true));
      back.focus({preventScroll:true});
    } catch { await stale() }
  }

  releasePrompt(task) {
    if (busy || !this.canWake(task) || wakeState(task) !== 4) return;
    const confirm = button('Confirm release',() => {
      if (!dialog.open || !confirm.isConnected || !this.canWake(task) || wakeState(task) !== 4) {
        $('#problem').textContent = 'Release unavailable. Review the current task.';
        confirm.disabled = true;
        return;
      }
      this.write(product,'release',{taskId:task.id});
    },'primary');
    const cancel = button('Keep on hold',() => dialog.close());
    modal('Release prompt?',node('div',task.attachments ? 'stack context-preview' : 'stack',
      muted(RoomProviderMenu.detail(task)),node('p','body',task.prompt),
      ...taskFiles(task),
      node('p','room-disclosure',this.supervised() ? 'The room worker can start as soon as you release this prompt.' :
        'Release makes this prompt ready. Select Start generation in Vroom tasks to run it.'),
      node('div','row',cancel,confirm)));
    cancel.focus();
  }

  async run(task,wake=0) {
    if (busy || this.supervised() || !this.current?.tasks?.includes(task) || waitingForAnswer(task)) return;
    if (task.kind === 'generation' && !this.approved(task)) return;
    if ((wake || task.status === 'sleeping') && (!this.canWake(task) ||
        ![3,5,6].includes(wake) || wakeState(task) !== wake)) return;
    if (task.kind === 'generation' && task.status === 'pending' && (task.retry || task.deferred) &&
        !globalThis.VroomPanes.generation_due(Date.now(),generationDeadline(task))) return;
    let problem;
    lock(true);
    try {
      await request('vroom.run',{id:this.current.id,taskId:task.id});
    } catch (err) { problem = err.message }
    finally { lock(false) }
    await refresh();
    if (data && problem) this.taskProblem(task.id,problem);
  }

  async report(tool,args,title,render,trigger) {
    if (busy) return;
    let problem;
    const prior = dialog.open && $('#content').firstElementChild;
    // Inert content loses keyboard focus before showModal can remember
    // its opener. Restore it only within the same signed-in room.
    // Touch and assistive activation can leave focus on an unrelated control.
    const opener = !prior && (trigger || document.activeElement);
    const origin = product, room = this.current;
    // A failed request refreshes the session. Keep its notice and retry
    // target within the original account, room and current grants.
    const inScope = () => data && canReadRooms(product) && product.id === origin.id &&
      product.user === origin.user && this.current?.id === room?.id && allow(tool) &&
      (tool !== 'vroom.context' || pluginEnabled(product,'pi.context'));
    const restore = () => {
      if (!inScope() || dialog.open || busy ||
          (document.activeElement !== document.body && !dialog.contains(document.activeElement))) return;
      const target = opener?.isConnected ? opener :
        opener?.id === 'build-vroom-context' && $('#build-vroom-context');
      if (!target) return;
      // A refreshed transcript can displace the polite live announcement.
      // Read the failure with the retry button when focus returns to it.
      if (problem && target.id === 'build-vroom-context') {
        target.setAttribute('aria-describedby','notice');
        target.addEventListener('blur',() => target.removeAttribute('aria-describedby'),{once:true});
      }
      target.focus({preventScroll:true});
    };
    lock(true);
    try {
      const packet = await request(tool,args);
      if (!inScope() || (prior && (!dialog.open || !prior.isConnected))) return;
      if (packet.product !== product.id) throw Error('Could not confirm the product.');
      const view = render(packet);
      view.append(node('details','',node('summary','','Full report'),node('pre','',JSON.stringify(packet,null,2))));
      // The live region becomes accessible again when this dialog closes.
      // Retire only this report's error, preserving unrelated notices.
      if ($('#notice').dataset.reportTool === tool) tell();
      modal(title,view);
    } catch (err) { problem = err.message }
    finally { lock(false) }
    // The dialog was inert during the request. Restore a keyboard target
    // after revealing the review, including after a budget change.
    if (!problem && dialog.open) {
      if (opener) dialog.addEventListener('close',restore,{once:true});
      $('#dismiss').focus({preventScroll:true});
    }
    if (problem) {
      if (prior && prior.isConnected) dialog.close();
      await refresh();
      if (inScope()) {
        tell(problem,true,tool);
        if (opener) restore();
      }
    }
  }

  async compactFromTile(p,summary,command) {
    if (busy || dialog.open || mode !== 'dashboard' || !canSummarize(p,summary)) return;
    await this.open(p,summary.id);
    const room = this.current;
    if (!data) return;
    if (mode !== 'vroom' || product.id !== p.id || product.user !== p.user ||
        room?.id !== summary.id || room.revision !== summary.revision || !canSummarize(product,room) ||
        product.catalogDigest !== p.catalogDigest || JSON.stringify(product.providers) !== JSON.stringify(p.providers) ||
        JSON.stringify(product.capabilities) !== JSON.stringify(p.capabilities)) {
      return tell('The Vroom or your access changed. Review the room before using /compact.',true);
    }
    return this.summarize(room,256,null,command);
  }

  summarize(room,keepRecentTokens = 256,fromPrompt = null,command = null) {
    const owner = product;
    if (busy || (fromPrompt ? !dialog.open || !fromPrompt.isConnected : dialog.open) ||
        this.current !== room || !canSummarize(owner,room)) return;
    const {id,revision} = room;
    const {user,id:productId} = owner;
    const grants = owner.permissions.slice();
    const providers = JSON.stringify(owner.providers);
    const sameAccess = p => p?.user === user && p.id === productId &&
      grants.length === p.permissions.length && grants.every(grant => p.permissions.includes(grant));
    const matches = (products,drafting) => {
      const p = products.find(item => item.id === productId);
      const row = p?.vrooms?.find(item => item.id === id && item.product === productId);
      return sameAccess(p) && row?.revision === revision && canSummarize(p,row) &&
        (!drafting || (JSON.stringify(p.providers) === providers && owner.catalogDigest === p.catalogDigest &&
          JSON.stringify(p.capabilities) === JSON.stringify(owner.capabilities)));
    };
    const scope = () => node('div','stack',node('h3','',room.title),
      muted(owner.name + ' · Revision ' + revision),
      muted('Shared with product readers on save. This replaces earlier context and keeps the full transcript.'));
    const current = () => this.current === room && product === owner && mode === 'vroom' &&
      !this.files && sameAccess(owner) && room.id === id && room.revision === revision && canSummarize(owner,room);
    const stale = 'The Vroom or your access changed. Review the latest context before saving.';

    // A quiet poll may still be in flight. Confirm the signed-in reader
    // and exact room again without replacing the draft's original scope.
    const save = async (view,fields,drafting) => {
      if (busy || !dialog.open || !view.isConnected || !current()) return;
      lock(true);
      let valid = false;
      try {
        const map = await request('map.view',active);
        valid = matches(map.products,drafting);
      } catch {
        // A failed access check cannot authorize the pending write.
      } finally { lock(false) }
      if (!dialog.open || !view.isConnected) return;
      if (!valid || !current()) {
        dialog.close();
        await refresh();
        if (data) tell(stale,true);
        return;
      }
      return this.write(owner,'compact',fields);
    };
    const preview = (keepRecentTokens,draft = '') => this.report('vroom.context',
      {id,revision,keepRecentTokens},'Summarize context',packet => {
        if (!current() || packet.id !== id || packet.revision !== revision ||
            packet.keepRecentTokens !== keepRecentTokens) throw Error(stale);
        const {through,previousThrough,entries,previousSummary,hash} = packet;
        const budget = node('input');
        Object.assign(budget,{type:'number',min:'1',max:'20000',step:'1',required:true,
          inputMode:'numeric',value:String(keepRecentTokens)});
        const update = node('button','','Update preview');
        const settings = node('form','summary-budget',node('label','','Recent tokens to keep',budget),update);
        const view = node('div','stack context-preview context-review',scope(),settings);
        const review = node('section','stack',muted(packet.estimatedTokens + ' estimated tokens · ' +
          packet.retainedTokens + ' retained'));
        const author = node('textarea');
        author.value = draft;
        author.autocomplete = 'off';
        author.spellcheck = false;
        let assistant;
        const hint = muted('Update the preview to review the new selection.');
        hint.setAttribute('role','status');
        view.append(hint,review);
        budget.oninput = () => {
          const changed = budget.valueAsNumber !== keepRecentTokens;
          if (changed) assistant?.clear();
          hint.hidden = update.disabled = !changed;
          review.hidden = changed;
        };
        budget.oninput();
        settings.onsubmit = event => {
          event.preventDefault();
          if (busy || !dialog.open || !view.isConnected || !current() || update.disabled ||
              !budget.reportValidity()) return;
          preview(budget.valueAsNumber,author.value);
        };
        if (previousSummary) review.append(node('h3','','Previous summary · Untrusted text'),
          node('p','body',previousSummary));
        if (through === previousThrough) {
          review.append(node('p','','No older messages to summarize. Keep fewer recent tokens or add more messages.'));
          return view;
        }
        if (!entries.length || typeof hash !== 'string' || !hash) throw Error(stale);
        const list = summaryMessages(id,entries);
        const choices = summaryChoices(owner,packet);
        review.append(node('h3','','Messages to summarize · ' + entries.length),
          muted(choices.length ? 'Untrusted text. Check the selection before drafting.' :
            'Untrusted text. Write your own summary. No model runs.'),list);
        if (choices.length) {
          const live = () => !busy && dialog.open && view.isConnected && current() &&
            budget.valueAsNumber === keepRecentTokens;
          view.checkScope = products => {
            if (dialog.open && !matches(products,true)) {
              assistant.clear();
              dialog.close();
            }
          };
          const verify = async (signal,retryPolicy) => {
            const map = await request('map.view',active,productId,signal);
            if (!live() || signal.aborted) return false;
            if (matches(map.products,true)) {
              if (!retryPolicy) return true;
              // Retry terms are specific to the plan, outside its digest
              // and the general provider list in map.view.
              const fresh = await request('vroom.context',{id,revision,keepRecentTokens},productId,signal);
              if (!live() || signal.aborted) return false;
              if (JSON.stringify(fresh) === JSON.stringify(packet)) return true;
            }
            assistant.clear();
            dialog.close();
            await refresh();
            if (data) tell(stale,true);
            return false;
          };
          assistant = summaryDraftPanel(packet,choices,author,live,verify,command?.focus);
          review.append(assistant.panel);
        } else if (command?.focus) {
          review.append(muted('No draft provider is available for this selection. Your focus was not sent.'));
        }
        // Never repopulate a cleared focus after the user changes the cut.
        command = null;
        author.rows = 3;
        author.required = true;
        author.setAttribute('aria-describedby','summary-limit');
        const limit = muted('');
        limit.id = 'summary-limit';
        const next = node('button','primary','Review summary');
        const form = node('form','stack',node('label','','Your summary',author),limit,next);
        author.oninput = () => {
          const message = author.value.trim(), bytes = new TextEncoder().encode(message).length;
          limit.textContent = bytes + ' of 1,024 UTF-8 bytes';
          author.setCustomValidity(!message ? 'Enter a summary.' :
            bytes > 1024 ? 'Limit the summary to 1,024 UTF-8 bytes.' : '');
        };
        author.oninput();
        form.onsubmit = event => {
          event.preventDefault();
          author.oninput();
          if (busy || !dialog.open || !view.isConnected || !current() ||
              budget.valueAsNumber !== keepRecentTokens || !author.reportValidity()) return;
          const message = author.value.trim();
          assistant?.clear();
          const confirmation = node('div','stack context-preview context-review',scope(),
            muted('Through message ' + through + ' of ' + packet.total + ' · ' + packet.retainedTokens + ' tokens retained'),
            node('p','body',message));
          const edit = button('Edit summary',() => {
            if (!dialog.open || !confirmation.isConnected || !current()) return;
            modal('Summarize context',view);
            author.focus();
          });
          confirmation.checkScope = view.checkScope;
          const submit = button('Save summary',() => save(confirmation,{message,keepRecentTokens,hash},!!assistant),'primary');
          confirmation.append(submit,edit);
          modal('Share this summary?',confirmation);
          edit.focus({preventScroll:true});
        };
        review.append(form);
        return view;
      });
    return preview(keepRecentTokens);
  }

  context(trigger) {
    if (!allow('vroom.context') || !pluginEnabled(product,'pi.context')) return;
    const {id,revision} = this.current;
    return this.report('vroom.context',{id,revision},'Vroom context',packet => {
      if (packet.id !== id || packet.revision !== revision) {
        throw Error('Could not confirm this context revision.');
      }
      const view = node('div','stack context-preview',
        node('h3','',this.current.title),
        muted(product.name + ' · Revision ' + revision + ' · ' + packet.bytes + ' bytes · ' + short(packet.digest)),
        muted(packet.evidence.length + ' evidence records · ' + packet.rules.length + ' rules · ' + packet.entries.length + ' messages'));
      if (packet.omitted || packet.omittedEntries || packet.omittedRules) {
        view.append(muted('Omitted · ' + packet.omitted + ' evidence records · ' +
          packet.omittedRules + ' rules · ' + packet.omittedEntries + ' messages'));
      }
      if (packet.staleCount) view.append(muted('Stale pins excluded · ' + packet.staleCount));
      for (const stale of packet.stale) view.append(node('p','stale','Excluded stale pin · ' + stale));
      if (packet.contextSummary) {
        const {message,through,sourceId,revision} = packet.contextSummary;
        view.append(node('h3','','Context summary · Untrusted text'),
          muted('Through message ' + through + ' · Revision ' + revision + ' · ' + sourceId),
          node('p','body',message));
      }
      if (packet.entries.length) {
        view.append(node('div','eyebrow','Untrusted room messages'));
        for (const entry of packet.entries) view.append(node('p','body',entry.message));
      }
      if (packet.evidence.length) view.append(node('div','eyebrow','Product evidence'));
      for (const e of packet.evidence) view.append(fact(e.title || e.id,e.snippet || e.id));
      return view;
    },trigger);
  }

  metrics() {
    return this.report('vroom.stats',{},'Vroom metrics',({storage,operations,phases,streams,usage,usageByModel,failedUsage,reportedUsage}) => {
      const counter = (label,value) => node('div','',node('dt','',label),node('dd','',value));
      const view = node('div','stack',node('h3','',product.name + ' · Product storage'),
        muted(storage.objects + ' objects · ' + storage.commits + ' commits · ' + storage.versions + ' versions'),
        muted(storage.liveBytes + ' live bytes · ' + storage.storedBytes + ' bytes including history'),
        node('h3','','Your model usage'),
        muted('Accepted responses across this product’s Vrooms.'),
        node('dl','room-usage',counter('Responses',usage.responses),counter('Input tokens',usage.inputTokens),
          counter('Output tokens',usage.outputTokens)));
      const table = (name,label,headings,rows) => {
        const grid = node('table','room-metrics ' + name,
          node('thead','',node('tr','',...headings.map(h => node('th','',h)))));
        grid.setAttribute('aria-label',label);
        const body = node('tbody');
        for (const [key,...values] of rows) {
          body.append(node('tr','',node('th','',key),...values.map(n => node('td','',n))));
        }
        grid.append(body);
        const scroll = node('div','room-metrics-scroll',grid);
        scroll.tabIndex = 0;
        view.append(scroll);
      };
      if (usageByModel?.models.length || usageByModel?.unattributed.responses) {
        const tokens = row => [row.responses,row.inputTokens,row.outputTokens];
        const rows = usageByModel.models.map(row => [row.provider + ' / ' + row.model,...tokens(row)]);
        if (usageByModel.unattributed.responses) rows.push(['Unattributed',...tokens(usageByModel.unattributed)]);
        table('room-models','Your model usage',['Provider / model','Responses','Input','Output'],rows);
      }
      if (failedUsage && reportedUsage) {
        view.append(node('h3','','Failed attempts'),
          muted('Only attempts with reported token counts are included.'));
        const tokens = row => [row.attempts,row.inputTokens,row.outputTokens];
        const rows = failedUsage.models.map(row => [row.provider + ' / ' + row.model,...tokens(row)]);
        if (failedUsage.unattributed.attempts) rows.push(['Unattributed',...tokens(failedUsage.unattributed)]);
        table('room-failed-models','Your failed attempts',['Provider / model','Attempts','Input','Output'],rows);
        view.append(node('h3','','All reported attempts'),
          node('dl','room-usage room-reported',counter('Attempts',reportedUsage.attempts),
            counter('Input tokens',reportedUsage.inputTokens),counter('Output tokens',reportedUsage.outputTokens)));
      }
      const percentiles = row => [row.p50Ms,row.p95Ms,row.p99Ms];
      if (streams?.length) {
        view.append(node('h3','','Your provider streams'),
          muted('Each delta is a piece of public text. It can contain several tokens.'));
        table('room-streams','Your provider streams',
          ['Provider','Outcome','Attempts','With text','Deltas'],
          streams.map(row => [row.provider,row.outcome,row.attempts,row.withText,row.deltas]));
        if (streams.some(row => row.firstDelta)) {
          view.append(node('h3','','Time to first text'),
            muted('Median times in milliseconds. A dash means no measurement.'));
          table('room-stream-times','Time to first text',
            ['Provider','Outcome','Provider text','Worker text','Saved preview'],
            streams.map(row => [row.provider,row.outcome,row.firstText?.p50Ms ?? '—',
              row.firstDelta?.p50Ms ?? '—',row.firstPreview?.p50Ms ?? '—']));
        }
      }
      if (phases) {
        view.append(node('h3','','Your task phases'));
        if (!phases.length) view.append(muted('No task phases recorded yet.'));
        else {
          const labels = new Map([
            ['pi.generation','Generation'],['vroom.context','Context'],['request','Request'],['check','Check'],
            ['done','Completed'],['sleeping','Waiting'],['faulted','Failed'],['aborted','Aborted'],
            ['next=request','Next request'],['next=check','Next check'],
          ]);
          const label = name => labels.get(name) || 'Other';
          view.append(muted('Phase durations across this product’s Vrooms, in milliseconds.'));
          table('room-phases','Your task phases',['Task','Phase','Outcome','Count','p50','p95','p99'],
            phases.map(row => [label(row.task),label(row.phase),label(row.outcome),
              row.count,...percentiles(row)]));
        }
      }
      view.append(node('h3','','Your operations'),muted('Latency percentiles are in milliseconds.'));
      if (!operations.length) view.append(muted('No completed operations yet.'));
      else {
        const labels = new Map([['vroom.first_delta','First worker text'],['vroom.first_preview','First saved preview']]);
        const timing = [];
        if (operations.some(op => op.action === 'vroom.first_delta')) timing.push('First worker text measures time from inference start to validated streaming output.');
        if (operations.some(op => op.action === 'vroom.first_preview')) timing.push('First saved preview measures time from inference start through local storage.');
        if (timing.length) view.append(muted(timing.join(' ')));
        table('room-operations','Your operations',['Action','Calls','Failed','Denied','p50','p95','p99'],
          operations.map(op => [labels.get(op.action) || op.action.replace(/^vroom\./,''),
            op.completed,op.failure,op.denied,...percentiles(op)]));
      }
      return view;
    });
  }

  newButton(p) {
    const add = button(icon('M12 5v14M5 12h14'),() => this.titleForm(p),'primary new-vroom');
    add.dataset.product = p.id;
    add.append(roomText('newRoom','New Vroom'));
    return add;
  }

  summaries(p) {
    return (p.vrooms || []).filter(s => s.product === p.id).sort((a,b) => b.updatedAt.localeCompare(a.updatedAt));
  }

  roomLink(p,s,mapped=false) {
    const link = button(icon(paths.comment),() => this.open(p,s.id),'room-link');
    link.title = roomAddress(s);
    const meta = s.messageCount + (s.messageCount === 1 ? ' message' : ' messages') +
      ' · ' + s.pinCount + (s.pinCount === 1 ? ' pin' : ' pins');
    const title = node('strong','',s.title), mark = sessionMark(s);
    if (mark) title.prepend(mark);
    link.append(node('span','',title,node('small','',mapped ? meta : meta + ' · ' + stamp(s.updatedAt))));
    if (!mapped) link.append(icon('m9 5 7 7-7 7'));
    link.dataset.room = s.id;
    return link;
  }

  // Only render controls supplied by the V host. The handle identifies
  // the current projection. No callback, HTML or path crosses the wire.
  editComponent(p, part) {
    const spec = part.form;
    const form = node('form','form page-editor');
    form.autocomplete = 'off';
    form.dataset.product = p.id;
    form.dataset.handle = spec.handle;
    form.append(muted(p.name + ' · ' + part.title));
    const inputs = new Map();
    for (const field of spec.fields) {
      const check = field.kind === 'checkbox';
      const control = node(field.kind === 'select' ? 'select' : 'input');
      if (field.kind === 'select') {
        for (const value of field.options) control.append(new Option(value,value));
      } else if (check) {
        control.type = 'checkbox';
        control.checked = field.value === 'true';
      } else {
        control.type = 'text';
        control.maxLength = 256;
      }
      if (!check) control.value = field.value;
      control.required = field.required;
      inputs.set(field.key,control);
      form.append(check ? node('label','page-check',control,field.label)
        : node('label','',field.label,control));
    }
    const actions = node('div','row');
    for (const item of spec.buttons) {
      const submit = node('button',actions.childElementCount ? '' : 'primary',item.label);
      submit.type = 'submit';
      submit.disabled = item.disabled;
      submit.value = item.key;
      actions.append(submit);
    }
    form.append(actions);
    form.onsubmit = event => {
      event.preventDefault();
      if (!event.submitter || busy || !dialog.open || !form.isConnected ||
          product?.id !== p.id || product.user !== p.user) return;
      const fields = Object.create(null);
      for (const [key,input] of inputs) {
        fields[key] = input.type === 'checkbox' ? String(input.checked) : input.value;
      }
      save('page.submit',{handle:spec.handle,action:event.submitter.value,fields});
    };
    modal(spec.legend,form);
    form.querySelector('input,select,button:not(:disabled)')?.focus();
  }

  preview(p) {
    const rooms = this.summaries(p);
    const heading = node('div','row',node('h3','','Vrooms · ' + rooms.length));
    addPluginSettings(heading,p);
    if (p.permissions.includes('vroom.write')) heading.append(this.newButton(p));
    const list = node('section','room-preview',heading);
    if (p.user && canReadRooms(p)) {
      const items = [], seen = new Set();
      for (const part of Array.isArray(p.pageComponents) ? p.pageComponents : []) {
        if (typeof part?.plugin !== 'string' || !part.plugin || seen.has(part.plugin) || typeof part.title !== 'string' ||
            !Array.isArray(part.lines) || !part.lines.every(line => typeof line === 'string')) continue;
        if (part.plugin === 'pi.context' &&
            (!p.permissions.includes('vroom.context') || !pluginEnabled(p,'pi.context'))) continue;
        items.push(part);
        seen.add(part.plugin);
      }
      const pages = productPages.render(p,items,part => {
        const item = node('section','product-page',node('h4','',part.title));
        item.dataset.plugin = part.plugin;
        for (const line of part.lines) item.append(node('p','',line));
        if (part.form?.handle && p.permissions.includes('vroom.write')) {
          if (part.form.summary) item.append(node('div','page-summary',part.form.summary));
          const edit = button(part.form.legend,() => {
            if (edit.isConnected && !busy && p === product && p.pageComponents?.includes(part)) this.editComponent(p,part);
          },'link page-open');
          item.append(edit);
        }
        return item;
      });
      if (pages.childElementCount) list.append(pages);
    }
    const recent = rooms.filter(s => !s.archived).slice(0,2);
    for (const s of recent) list.append(this.roomLink(p,s));
    if (!rooms.length) list.append(muted('No conversations yet for ' + p.name + '.'));
    if (recent.length < rooms.length) list.append(button('All Vrooms',() => {
      this.search = {product:p.id};
      $('#rooms').click();
    },'link'));
    return list;
  }

  links(parent,p,rooms,add = room => parent.append(this.roomLink(p,room))) {
    let offset = 0;
    const more = button('Show more Vrooms',() => {
      more.remove();
      append();
    },'link');
    const append = () => {
      for (const room of rooms.slice(offset,offset + this.pageSize)) add(room);
      offset += this.pageSize;
      if (offset < rooms.length) parent.append(more);
    };
    append();
  }

  mapRooms(section,p,rooms) {
    // Resolve ancestry only inside the filtered, readable product. Place
    // parents before children so pagination never leaves a dangling edge.
    const byId = new Map(rooms.map(s => [s.id,s]));
    const ordered = [], seen = new Set();
    for (const room of rooms) {
      const branch = [];
      for (let s = room; s && !seen.has(s.id); s = byId.get(s.sourceId)) {
        seen.add(s.id);
        branch.push(s);
      }
      ordered.push(...branch.reverse());
    }
    const roots = node('ul','room-chain'), nodes = new Map();
    section.append(roots);
    this.links(section,p,ordered,s => {
      const parent = nodes.get(s.sourceId);
      const link = this.roomLink(p,s,true);
      const label = link.lastChild;
      if (s.archived) label.prepend(node('small','room-archived',roomText('archived','Archived')));
      let group = roots;
      if (parent) {
        const source = byId.get(s.sourceId);
        const version = s.sourceRevision ? ' · r' + s.sourceRevision : '';
        label.append(node('small','room-origin','Fork of ' + source.title + version));
        if (!parent.lastChild.matches('ul')) parent.append(node('ul','room-chain'));
        group = parent.lastChild;
      }
      const copy = copyButton('Copy ' + s.title + ' link',roomAddress(s),true);
      const cell = node('div','room-cell',link,copy);
      const item = node('li',parent ? 'room-node room-fork' : 'room-node',cell);
      group.append(item);
      nodes.set(s.id,item);
    });
  }

  directory() {
    // Index only the granted summaries already present in map.view. Typing
    // never fetches, searches, or caches another room's private transcript.
    const fold = value => value.normalize('NFKC').toLowerCase();
    const products = data.products.filter(canReadRooms).map(p => ({
      p, name:fold(p.name + ' ' + p.id),
      rows:this.summaries(p).map(s => ({s,uri:roomAddress(s),name:fold(s.title + ' ' + s.id)})),
    }));
    const query = node('input'), scope = node('select'), status = node('select');
    query.type = 'search';
    query.placeholder = 'Search product, Vroom or vroom:// link';
    query.setAttribute('aria-label','Search Vrooms');
    query.maxLength = 256;
    query.autocomplete = 'off';
    query.value = this.search.query || '';
    scope.setAttribute('aria-label','Vroom product');
    scope.add(new Option('All products',''));
    for (const {p} of products) scope.add(new Option(p.name,p.id));
    scope.hidden = products.length < 2;
    if (products.some(({p}) => p.id === this.search.product)) scope.value = this.search.product;
    status.setAttribute('aria-label','Vroom status');
    status.add(new Option('All statuses',''));
    status.add(new Option('Active','active'));
    status.add(new Option(roomText('archived','Archived'),'archived'));
    status.value = this.search.status || '';
    const count = muted(''), list = node('div','stack');
    count.setAttribute('role','status');
    const toggle = (mapped,path,label) => {
      const control = button(icon(path),() => {
        if (this.mapped === mapped) return;
        this.mapped = mapped;
        update();
      });
      control.append(label);
      return control;
    };
    const asList = toggle(false,'M4 6h1m4 0h11M4 12h1m4 0h11M4 18h1m4 0h11','List');
    const asMap = toggle(true,'M3 3h6v5H3zM14 10h7v4h-7zm0 8h7v4h-7zM6 8v12h8m-8-8h8','Room map');
    const toggleBar = node('div','room-toggle',asList,asMap);
    toggleBar.setAttribute('role','group');
    toggleBar.setAttribute('aria-label','Vroom layout');
    const clear = button('Clear filters',() => {
      query.value = scope.value = status.value = '';
      update();
      query.focus();
    },'link');
    const update = () => {
      this.search = {query:query.value,product:scope.value,status:status.value};
      const terms = fold(query.value).trim().split(/\s+/).filter(Boolean);
      const link = query.value.trim().startsWith('vroom://') ? query.value.trim() : '';
      clear.hidden = !terms.length && !status.value && (!scope.value || scope.hidden);
      asList.setAttribute('aria-pressed',String(!this.mapped));
      asMap.setAttribute('aria-pressed',String(this.mapped));
      list.className = this.mapped ? 'room-map' : 'stack';
      let matches = 0;
      list.replaceChildren();
      for (const {p,name,rows} of products) {
        if (scope.value && p.id !== scope.value) continue;
        const remaining = terms.filter(term => !name.includes(term));
        const rooms = rows.filter(row =>
          (!status.value || row.s.archived === (status.value === 'archived')) &&
          (link ? row.uri.startsWith(link) : remaining.every(term => row.name.includes(term)))).map(row => row.s);
        if (!rooms.length && (status.value || remaining.length)) continue;
        matches += rooms.length;
        const title = button(productIcon(p),() => this.back(p),'room-product');
        title.append(p.name);
        const heading = node('div','row',title);
        addPluginSettings(heading,p);
        if (p.permissions.includes('vroom.write')) heading.append(this.newButton(p));
        const section = node('section',this.mapped ? 'room-branch' : 'room-group',heading);
        if (this.mapped) {
          section.setAttribute('aria-label',p.name);
          this.mapRooms(section,p,rooms);
        } else {
          this.links(section,p,rooms.filter(s => !s.archived));
          const archived = rooms.filter(s => s.archived);
          if (archived.length) {
            const archive = node('details','',node('summary','','Archived · ' + archived.length));
            archive.open = !!(terms.length || status.value);
            this.links(archive,p,archived);
            section.append(archive);
          }
        }
        if (!rooms.length) section.append(muted('No conversations yet.'));
        list.append(section);
      }
      count.textContent = matches + (matches === 1 ? ' Vroom' : ' Vrooms');
      if (!list.childElementCount) list.append(node('p','empty','No Vrooms match these filters.'));
    };
    query.oninput = () => {
      if (query.value.trim().startsWith('vroom://')) scope.value = status.value = '';
      update();
    };
    scope.onchange = status.onchange = update;
    query.onkeydown = e => {
      if (e.key !== 'Enter' || !acceptsRoomKey(e)) return;
      const uri = query.value.trim();
      for (const {p,rows} of products) {
        const match = rows.find(row => row.uri === uri);
        if (match) {
          this.open(p,match.s.id);
          return;
        }
      }
    };
    update();
    return node('div','room-index',node('div','row',node('h2','','Product Vrooms'),toggleBar),
      muted('Paste a vroom:// link and press Enter to open a room you can access.'),
      node('div','room-search',query,scope,status),node('div','row',count,clear),list);
  }

  // Only a signed-in portfolio can attach this snapshot. A missing or
  // newer declaration still leaves the transcript readable at level two.
  detail() {
    const current = data?.personalDetail;
    return current?.key === 'pi.transcript.detail' && current.version === 1 &&
      [1,2,3,4].includes(current.value) && Number.isInteger(current.revision) &&
      current.revision >= 0 && current.revision <= 2147483647 ? current : null;
  }

  detailControl(heading) {
    const source = this.detail();
    if (!source) return;
    const levels = ['Compact','Standard','Grouped','Expanded'];
    const select = node('select','room-detail');
    select.setAttribute('aria-label',webText('pi.transcript.detail','Transcript detail'));
    select.title = webText('pi.transcript.detailHint','Transcript detail for all your Vrooms on this map');
    for (const [index,label] of levels.entries()) select.add(new Option(data?.presentation?.locale === 'en' ? label : webText('pi.transcript.level' + (index + 1),label),String(index + 1)));
    select.value = String(source.value);
    select.onchange = async () => {
      if (busy || this.detail() !== source || !select.isConnected) return;
      const value = Number(select.value);
      if (value === source.value) return;
      const room = this.current, user = product.user;
      let issue = '';
      lock(true);
      try {
        await request('preferences.save',{key:source.key,version:source.version,revision:source.revision,value});
      } catch (error) {
        issue = error.message === 'Personal preference changed' ?
          'Transcript detail changed elsewhere. Check the latest setting.' :
          'Could not confirm transcript detail. Check the latest setting.';
      } finally { lock(false); }
      // Reconcile even if a committed write lost its response.
      await refresh();
      if (!data || product.user !== user || this.current?.id !== room.id || this.current.product !== room.product) return;
      if (issue) tell(issue,true);
      else if (this.detail()?.value === value) tell('Transcript detail saved.');
      else tell('Transcript detail changed. Check the latest setting.',true);
      $('.room-detail')?.focus({preventScroll:true});
    };
    heading.append(node('label','room-detail-label',roomText('detail','Detail'),select));
  }

  settings(room) {
    const actions = node('div','actions');
    if (room.archived) actions.append(button('Restore',() => this.confirm('restore')));
    else {
      actions.append(button('Rename',() => this.titleForm(product,'rename')),
        button('Fork',() => this.titleForm(product,'fork')));
      if (room.activeTasks) actions.append(muted('Finish or abort active tasks before resetting or archiving.'));
      else actions.append(button('Reset context',() => this.confirm('reset')),button(webText('pi.sessions.archiveHeading','Archive'),() => this.confirm('archive')));
    }
    return node('details','vroom-settings',node('summary','',roomText('manage','Manage')),actions);
  }

  // Partial output is never a message, reference or document. Render it as
  // literal text, with no actions, even when the model returns markup.
  partial(preview,live,steps) {
    const label = live ? 'Generating' : 'Interrupted';
    const card = node('article','room-partial ' + (live ? 'room-live-preview' : 'room-interrupted'),
      node('div','byline',node('strong','',preview?.model ? label + ' · ' + preview.model : label)));
    // V has already ordered and filtered these rows. They are read-only
    // indicators, never tool commands, actions or formatted model output.
    const detail = this.detail()?.value ?? 2;
    const compact = node('details','room-activity',node('summary','',roomText('activity','Activity')));
    const show = rows => {
      for (const step of rows || []) {
        const message = step.kind === 'thought' ? (step.streaming ? 'Thinking…' : 'Thinking complete') :
          step.kind === 'call' ? 'Preparing tool · ' + step.name : '';
        if (!message) continue;
        const line = node('div','room-live-step muted',message);
        if (detail === 1) compact.append(line);
        else if (detail === 3 && step.kind === 'thought') {
          card.append(node('details','room-activity',node('summary','','Thinking status'),line));
        } else card.append(line);
      }
    };
    if (detail === 1 && (steps?.before?.length || steps?.after?.length)) card.append(compact);
    show(steps?.before);
    if (preview) card.append(muted('Partial response · Untrusted model output'),node('p','body',preview.text));
    show(steps?.after);
    card.setAttribute('aria-label',label + ' response');
    if (live) card.setAttribute('aria-live','off');
    return card;
  }

  replacePage(room,entries,end,position) {
    const next = this.timeline(room,entries,end);
    $('.vroom-log').replaceWith(next);
    if (position) this.liveRows?.settle();
    this.scroll.watch(next,position);
  }

  timeline(room,entries,end = entries.length) {
    this.liveRows?.clear();
    const content = node('div','room-entries');
    const transcript = node('div','vroom-log',content);
    transcript.setAttribute('aria-label','Vroom transcript');
    transcript.setAttribute('role','log');
    transcript.tabIndex = 0;
    transcript.dataset.total = entries.length;
    transcript.dataset.end = end;
    const first = Math.max(0,end - this.visible);
    transcript.dataset.first = first;
    const inherited = room.answerRevision > 0 && entries.findLast(e => e.inherited && e.action === 'respond' &&
      e.role === 'assistant' && typeof e.message === 'string' && e.message.trim());
    const answers = new Map();
    const generations = new Set(room.tasks?.filter(t => t.kind === 'generation').map(t => t.id));
    if (first) content.append(button('Load earlier entries · ' + first,() => {
      const position = this.scroll.capture();
      this.visible += this.pageSize;
      this.replacePage(room,entries,end,position);
    },'link'));
    const detail = this.detail()?.value ?? 2;
    let group;
    for (let index=first; index<end; index++) {
      const entry = entries[index];
      if (turn(entry)) {
        const post = node('article','room-post');
        if (!entry.inherited) post.dataset.entryRevision = entry.revision;
        if (entry.action === 'respond') {
          post.classList.add('room-response');
          post.append(node('div','byline',node('strong','','Assistant · ' + entry.model),entry.provider + ' · ' + stamp(entry.at)),
            muted('Untrusted model output'));
          const notice = completionNotice(entry.result);
          if (notice) post.append(node('p','room-completion',notice));
        } else {
          post.append(byline(entry.actor,entry.at));
          if (entry.action === 'reset') post.append(muted('Started a new context with this note'));
          if (entry.action === 'generate') {
            post.classList.add('room-generation');
            const source = entry.wake === 'time' ? 'Scheduled prompt' : entry.wake === 'signal' ? 'Released prompt' : 'Prompt';
            post.append(muted(source + ' to ' + entry.provider));
          }
        }
        post.append(documentComments(room,entry));
        // An inherited prefix belongs to the fork at its first local
        // revision. Never report the source room's revision as a child mark.
        if (entry.action === 'respond' && entry.role === 'assistant' && entry.message.trim() &&
            (!entry.inherited || entry === inherited)) {
          const body = post.querySelector('.body');
          if (body) answers.set(body,entry.inherited ? 1 : entry.revision);
        }
        if (allow('vroom.handoff')) {
          post.firstChild.append(copyButton('Copy entry ' + entry.revision + ' reference',entryAddress(room,entry),true));
        }
        if (entry.inherited) post.append(muted('From original Vroom'));
        content.append(post);
      } else {
        const interrupted = entry.interrupted && ['abort','fail','claim'].includes(entry.action);
        if (interrupted) content.append(this.partial(entry.interrupted,false));
        const pollTime = deadlineTime(entry.pollAt);
        const wakeTime = localTime(entry.wakeAt);
        const title = entry.action === 'respond' ? (completionNotice(entry.result,true) || 'No text returned.') :
          entry.action === 'hold' ? (entry.waitForRelease ? 'Held prompt' + (wakeTime ? ' · Release by ' + wakeTime : '') :
            'Scheduled prompt' + (wakeTime ? ' for ' + wakeTime : '')) :
          entry.action === 'release' ? 'Released prompt' :
          entry.action === 'resume' ? 'Resumed generation after context review' :
          entry.action === 'tool_intent' ? 'Requested a catalog tool' :
          entry.action === 'tool_result' ? 'Recorded the tool result' :
          entry.action === 'tool_load' ? 'Loaded matching tools' :
          entry.action === 'fail' && entry.reason === 'release_expired' ? generationIssue(entry) :
          entry.action === 'deferred' ? (pollTime ? 'Reply check scheduled for ' + pollTime : 'Waiting for reply') :
          entry.action === 'claim' && entry.poll === true ? 'Checking for reply' :
          entry.action === 'queue' ? 'Queued follow-up' : (interrupted || entry.retry || generations.has(entry.taskId) ? {
          claim:'Started generation',fail:generationIssue(entry),abort:'Aborted generation',
        } : {
          create:'Created the Vroom',fork:'Forked the conversation',rename:'Renamed the Vroom',
          tool_search:'Searched approved tools',clear_tools:'Cleared a personal tool selection',
          compact:entry.automatic === true ? 'Saved a model-written context summary' : 'Saved a context summary',
          set_provider:'Updated the default model provider',
          set_compaction:'Updated the room context budget',
          archive:'Archived the Vroom',restore:'Restored the Vroom',reset:'Started a new context',
          put_file:'Saved a file',edit_file:'Edited a file',move_file:'Moved a file',remove_file:'Removed a file',
          pin:'Pinned a record',unpin:'Removed a pin',submit:'Queued a check',abort:'Aborted a check',
          claim:'Started a check',complete:'Completed a check',fail:'Check failed',
        })[entry.action] || entry.action;
        const item = entry.action === 'tool_load' ? '' :
          entry.title || entry.target || (entry.destination ? entry.path + ' → ' + entry.destination : entry.path);
        const event = node('div',entry.action === 'respond' ? 'room-event room-receipt' : 'room-event',
          icon(entry.action === 'pin' ? paths.link : paths.check),
          node('span','',title + (item ? ' · ' + item : '')),byline(entry.actor,entry.at));
        // Group adjacent routine steps only. Never fold a message, an
        // interruption, a retry, an approval, a failure or another turn.
        const routine = ['tool_intent','tool_result','tool_load'].includes(entry.action) ||
          (detail === 1 && entry.action === 'claim' && generations.has(entry.taskId));
        if (detail < 4 && routine && entry.taskId && !interrupted && !entry.retry) {
          if (!group || group.element !== content.lastElementChild || group.task !== entry.taskId ||
              group.source !== entry.sourceId) {
            const summary = node('summary');
            const element = node('details','room-activity',summary);
            element.open = detail === 2;
            group = {element,summary,task:entry.taskId,source:entry.sourceId,count:0};
            content.append(element);
          }
          group.element.append(event);
          group.summary.textContent = ++group.count + (group.count === 1 ? ' step' : ' steps');
        } else content.append(event);
      }
      // The filtered transcript is append-only. Its index is unique even
      // when an inherited revision repeats in the local room.
      const row = content.lastElementChild;
      row.dataset.scrollRow = index;
      // A routine group can gain another first member on a page swap.
      row.dataset.scrollAnchor ??= index + '/' + (entry.inherited ? 'fork' : 'local') + '/' + entry.revision;
    }
    if (end < entries.length) {
      content.append(button('Load later entries · ' + (entries.length - end),() => {
        const next = Math.min(entries.length,end + this.pageSize);
        this.visible = next - first;
        this.replacePage(room,entries,next,this.scroll.capture());
      },'link'));
    } else if (!room.archived) {
      const committed = new Set(entries.filter(e => !e.inherited && e.action === 'respond').map(e => e.taskId));
      for (const task of room.tasks || []) {
        if (!globalThis.VroomReader.preview(!room.archived,task,committed.has(task.id))) continue;
        this.liveRows ??= new globalThis.VroomReader.LiveRows();
        const viewer = product.user;
        this.liveRows.publish(task.id,() => {
          if (!transcript.isConnected || this.current !== room || viewer !== product?.user ||
              product.id !== room.product || !canReadRooms(product)) return;
          content.append(this.partial(task.preview,true,task.streamSteps));
        });
      }
      if (!room.messageCount && allow('vroom.write')) {
        const asleep = room.tasks?.some(t => t.status === 'sleeping' && t.kind === 'generation');
        const empty = node('div','room-prompt',icon(paths.comment),
          node('h3','',asleep ? 'Prompt saved' : 'Start the conversation'),
          muted(asleep ? 'The prompt appears here when generation starts.' :
            'Describe the outcome you need, then pin relevant catalog records.'));
        if (asleep) empty.append(button('View Vroom tasks',() => {
          const title = board.querySelector('.room-checks h3');
          if (title) {
            title.tabIndex = -1;
            title.focus();
            title.scrollIntoView({block:'start'});
          }
        },'link'));
        content.append(empty);
      }
    }
    this.reader.watch(room,answers,transcript);
    return transcript;
  }

  draftKey(room,action='message',afterTaskId) {
    return JSON.stringify([product.user,room.product,room.id,action,afterTaskId]);
  }

  providers() {
    return allow('vroom.generate') ? RoomProviderMenu.choices(product.providers) : [];
  }

  approved(task) {
    return (!task.attachments || canAttachFiles(product)) && this.providers().some(p => RoomProviderMenu.approved(p,task));
  }

  ask(room,afterTaskId) {
    const providers = this.providers();
    if (busy || !providers.length || room.archived || room !== this.current) return;
    const key = this.draftKey(room,'generate',afterTaskId);
    const draft = this.drafts.get(key);
    const previous = afterTaskId && room.tasks.find(t => t.id === afterTaskId && t.kind === 'generation' &&
      t.actor === taskActor() && ['pending','running'].includes(t.status));
    // Resolve exact pairs from this snapshot. Only indices cross the V
    // boundary. A revoked ID stays unavailable even on a known provider.
    const position = pair => providers.findIndex(p => RoomProviderMenu.approved(p,pair)) + 1 || -1;
    const stored = RoomProviderMenu.saved(room);
    const setting = stored ?? room.suggestedModel;
    const saved = room.providerUnavailable ? -1 : setting ? position(setting) : 0;
    const choice = globalThis.VroomSession.choice(providers.length,saved,
      draft ? position(draft) : 0,previous ? position(previous) : 0);
    if (afterTaskId && (!previous || choice < 0 || (draft && !RoomProviderMenu.same(draft,previous)) ||
        room.tasks.some(t => t.waitingFor === afterTaskId))) {
      // Never turn a rejected follow-up into a standalone request.
      modal('Follow-up unavailable',node('div','stack',muted('This task can no longer accept a follow-up.'),
        node('p','body',draft?.prompt || '')));
      return;
    }
    const worker = node('select'), description = muted(''), prompt = node('textarea');
    worker.id = 'vroom-provider';
    worker.required = true;
    worker.add(new Option('Choose a provider',''));
    for (const p of providers) {
      const label = RoomProviderMenu.label(p);
      worker.add(new Option(label,label));
    }
    if (choice < 0) return;
    worker.selectedIndex = choice;
    worker.disabled = !!previous;
    const level = node('select'), levelLabel = node('label','','Thinking level',level), note = muted('');
    level.id = 'vroom-thinking-level';
    level.setAttribute('aria-label','Thinking level');
    note.id = 'vroom-thinking-preview';
    note.setAttribute('role','status');
    level.setAttribute('aria-describedby',note.id);
    for (const name of globalThis.VroomSession.levels) level.add(new Option(name,name));
    level.value = previous?.thinkingLevel ?? draft?.thinkingLevel ?? (saved > 0 ? setting.thinkingLevel : undefined) ?? 'medium';
    // Neither disabled picker supplies a follow-up's target. Resolve the
    // original request again and require the same effective level.
    const selected = () => previous ? providers[choice-1] :
      providers.find(p => RoomProviderMenu.label(p) === worker.value);
    const target = () => {
      const row = selected();
      if (!row) return null;
      const requested = previous ? previous.thinkingLevel : row.levels ? level.value : undefined;
      return RoomProviderMenu.resolve(row,requested);
    };
    const budget = node('div','stack');
    const showBudget = pair=>{
      budget.hidden = true;
      budget.replaceChildren();
      if (previous || !pair || !canAttachFiles(product) || !allow('vroom.write') || !allow('vroom.run')) return;
      const owner=product, policy=owner.providers.find(p=>p.name===pair.provider);
      const options=policy?.compactionPolicies?.filter(r=>r.modelId===(pair.modelId||'')) || [];
      const active=room.compactionProfile;
      if (!options.some(r=>r.profile) && !active && !room.compactionUnavailable) return;
      const menu=node('select');
      menu.add(new Option('Worker defaults',''));
      for (const r of options) if (r.profile) menu.add(new Option(r.profile,r.profile));
      menu.value=room.compactionProvider===pair.provider ? active : '';
      const status=muted('');
      const save=button('Save room budget',()=>{
        if (busy || pressure || room!==this.current || product!==owner ||
            !RoomProviderMenu.same(pair,target()) || !dialog.open) return;
        const name=menu.value;
        if (name && !options.some(r=>r.profile===name)) return;
        this.write(owner,'set_compaction',name ? {...pair,profile:name} : {provider:'',profile:''});
      });
      const explain=()=>{
        const r=options.find(row=>row.profile===menu.value);
        const changed=!!room.compactionUnavailable || (menu.value ?
          room.compactionProvider!==pair.provider || active!==menu.value : !!active);
        save.disabled=!changed;
        menu.setCustomValidity(changed && menu.value!==initial ? 'Save the room budget or restore the current selection.' : '');
        save.textContent=menu.value ? 'Save room budget' : 'Clear room budget';
        const selected=room.compactionUnavailable ? 'Saved budget unavailable. ' :
          active && room.compactionProvider!==pair.provider ? 'Current budget uses '+room.compactionProvider+'. ' : '';
        status.textContent=selected+(r ? (r.enabled ? 'Reserve '+r.reserveTokens+' tokens. Keep the latest '+
          r.keepRecentTokens+' tokens. ' : 'Manual summaries only. ') : '')+
          (changed ? 'Saving changes the budget for everyone in this room.' : 'Applies to new prompts in this room.');
      };
      const initial=menu.value;
      menu.onchange=()=>{ pressure?.abort(); explain(); };
      explain();
      budget.append(node('label','','Room context budget',menu),status,node('div','row',save));
      budget.hidden=false;
    };
    let reviewed;
    const describe = () => {
      const row = selected();
      reviewed = target();
      showBudget(reviewed);
      const cache = row && RoomProviderMenu.cache(room,row);
      description.textContent = [row?.description,cache].filter(Boolean).join(' · ');
      description.hidden = !description.textContent;
      levelLabel.hidden = note.hidden = !row?.levels;
      level.disabled = !!previous || levelLabel.hidden;
      note.textContent = row?.levels && reviewed ? RoomProviderMenu.thinking(reviewed)+
        ' · Supports '+row.levels.join(', ') : '';
    };
    describe();
    prompt.id = 'vroom-prompt';
    prompt.required = true;
    prompt.rows = 4;
    prompt.maxLength = 4096;
    prompt.value = draft?.prompt || '';
    prompt.placeholder = 'Ask about this product or the pinned records…';
    let pressure;
    const remember = () => {
      pressure?.abort();
      const value = {...(reviewed || {provider:''}),prompt:prompt.value,requestId:crypto.randomUUID()};
      if (files) Object.assign(value,files.metadata(),files.state());
      if (timing) value.timing = {...timing.state};
      this.drafts.set(key,value);
      return value;
    };
    const edit = () => { files?.resetRead(); remember() };
    level.onchange = worker.onchange = () => { describe(); edit() };
    prompt.oninput = edit;
    const submit = node('button','primary',previous ? 'Queue follow-up' : 'Generate response');
    const timing = previous ? null : promptTiming(draft,edit,submit,this.supervised());
    const files = promptReferences(room,draft,remember,submit,prompt,selected,
      () => !previous && timing.state.mode !== 2 &&
        product.providers.some(p=>p.name===target()?.provider && p.allowAutoCompact===true),afterTaskId);
    const form = node('form','form room-ask',
      muted(product.name + ' · ' + room.title + ' · Revision ' + room.revision),
      node('label','','Provider',worker),description,levelLabel,note,budget,node('label','','Prompt',prompt),
      ...(files ? [files.view] : []),...(timing ? [timing.view] : []),
      node('p','room-disclosure','The selected worker receives your prompt and a bounded context packet' +
        (timing ? ' from this revision.' : '.') +
        ' Product readers can see your prompt on submission and all responses, including partial responses.'),
      node('div','row',muted('4,096 bytes max'),submit));
    if (!previous && saved) {
      form.firstChild.after(muted(saved < 0 ? 'The saved provider is unavailable. Choose a provider for this prompt.' :
        stored ? 'Vroom default · ' + RoomProviderMenu.detail(stored) + '. Change it with /model on this Vroom’s dashboard panel.' :
        (room.suggestionSource==='policy' ? 'Product default · ' : 'Suggested model · ') + RoomProviderMenu.detail(setting)));
    }
    if (previous) {
      form.firstChild.after(muted('This follow-up waits for the previous answer and uses context through that answer.'),
        node('details','',node('summary','','Previous prompt'),node('p','body',previous.prompt || '')));
    }
    form.onsubmit = async e => {
      e.preventDefault();
      if (pressure || busy) return;
      const text = composerText(files?.input() || prompt);
      if (!text) {
        $('#problem').textContent = 'Enter a prompt of 1 to 4,096 bytes.';
        return;
      }
      const pair = target();
      if (!form.isConnected || !dialog.open || room !== this.current) return;
      if (!reviewed || !pair || !RoomProviderMenu.same(reviewed,pair) || !this.approved(pair)) {
        $('#problem').textContent = 'Review the provider and thinking level before submitting.';
        return;
      }
      if (files && !files.ready()) return;
      if (files && !files.canSubmit()) {
        $('#problem').textContent = 'Preview the selected files before submitting.';
        return;
      }
      const fields = previous ? {afterTaskId} : timing.fields();
      if (!fields) return;
      const current = this.drafts.get(key);
      const proposal = current?.prompt === prompt.value && RoomProviderMenu.same(current,pair) &&
        current.includeTools===files?.metadata().includeTools ? current : remember();
      const {requestId} = proposal;
      const send = () => {
        // A lost two-step receipt must never turn into a plain generation.
        if (proposal.attemptedPlan) {
          $('#problem').textContent = 'Check the previous automatic summary request. Edit the prompt to send a separate request.';
          return;
        }
        proposal.sent = true;
        submit.textContent = previous || fields.wakeAt || fields.waitForRelease ? 'Queuing…' : 'Generating…';
        this.write(product,'generate',{prompt:text,...pair,requestId,...fields,...files?.metadata(),...files?.takePermission()});
      };
      const owner = product, {id,revision} = room;
      const offer = owner.providers.filter(p=>p.name === pair.provider);
      if (offer.length === 1 && !Object.hasOwn(offer[0],'compaction')) return send();
      const policy = offer.length === 1 && offer[0].compaction;
      if (!pressurePolicy(policy) || !owner.user || !canAttachFiles(owner) || !allow('vroom.write') || !allow('vroom.run')) {
        $('#problem').textContent = 'Context check unavailable. Review the provider and context access.';
        return;
      }
      // Keep the controls editable while checking. Changing any selection
      // discards the answer, including an outstanding Send anyway choice.
      const op = pressure = new AbortController();
      const pending = muted('Checking context…');
      const view = node('section','stack context-pressure',pending);
      const controls = submit.parentElement;
      view.setAttribute('role','status');
      controls.hidden = true;
      controls.before(view);
      $('#problem').textContent = '';
      op.signal.onabort = () => {
        pressure = null;
        controls.hidden = false;
        view.remove();
        if (form.hidden && form.isConnected && dialog.open) {
          form.hidden = false;
          modal('Ask model',form);
          if (files) files.focus();
          else prompt.focus();
        }
      };
      dialog.addEventListener('close',()=>op.abort(),{once:true,signal:op.signal});
      const live = () => pressure === op && dialog.open && view.isConnected && room === this.current &&
        room.revision === revision && product === owner && mode === 'vroom' && !busy;
      const validate = () => {
        const latest = target();
        if (!live() || !latest || !RoomProviderMenu.same(pair,latest) || !this.approved(pair) ||
            this.drafts.get(key)?.requestId !== requestId || composerText(files?.input() || prompt) !== text ||
            (files && !files.canSubmit()) || (timing && JSON.stringify(timing.fields()) !== JSON.stringify(fields))) {
          throw Error();
        }
      };
      const verify = async () => {
        validate();
        const map = await request('map.view',active,owner.id,op.signal);
        validate();
        const p = map.products.find(p=>p.id === owner.id);
        const row = p?.vrooms?.find(r=>r.id === id && r.product === owner.id);
        if (!canAttachFiles(p) || p.user !== owner.user || row?.revision !== revision || row.archived ||
            row.activeTasks !== room.activeTasks || p.catalogDigest !== owner.catalogDigest ||
            JSON.stringify(p.permissions) !== JSON.stringify(owner.permissions) ||
            JSON.stringify(p.capabilities) !== JSON.stringify(owner.capabilities) ||
            JSON.stringify(p.providers) !== JSON.stringify(owner.providers)) {
          op.abort();
          dialog.close();
          await refresh();
          if (data) tell('The Vroom or your access changed. Check the current prompt before sending.',true);
          return false;
        }
        return true;
      };
      const failed = () => {
        if (pressure !== op) return;
        op.abort();
        if (dialog.open && form.isConnected) $('#problem').textContent = 'Context check unavailable. Review the prompt and try again.';
      };
      try {
        if (!(await verify())) return;
        validate();
        // Never consume the one-time tool consent for a text estimate.
        const estimate = () => request('vroom.context',{id,revision,...pair,prompt:text},owner.id,op.signal);
        const report = await estimate();
        if (!validPressure(report,room,pair,offer[0])) throw Error();
        if (!(await verify())) return;
        validate();
        if (report.status === 'ready') {
          op.abort();
          return send();
        }
        const blocking = report.status === 'blocking';
        const actions = node('div','pressure-actions');
        const decide = async review => {
          if (!live() || actions.inert || (!review && blocking)) return;
          actions.inert = true;
          try {
            if (!(await verify())) return;
            validate();
            op.abort();
            if (review) this.summarize(room,report.keepRecentTokens,form);
            else send();
          } catch { failed() }
        };
        if (canSummarize(owner,room)) actions.append(button('Review older messages',()=>decide(true),'primary'));
        if (!blocking) actions.append(button('Send anyway',()=>decide(false)));
        const automatic = () => blocking && canSummarize(owner,room) && offer[0].allowAutoCompact === true &&
          !previous && timing?.state.mode === 0 && !Object.keys(fields).length && files?.plain();
        if (automatic()) actions.append(button('Review automatic summary',async event => {
          if (!live() || actions.inert || !automatic()) return;
          actions.inert = true;
          event.currentTarget.textContent = 'Checking messages…';
          const readPlan = async () => {
            const plan = await request('vroom.context',{id,revision,keepRecentTokens:report.keepRecentTokens},owner.id,op.signal);
            validate();
            if (!automatic() || !plan ||
                !['product','id','revision','keepRecentTokens','through','total','previousThrough'].every(k=>plan[k]===report[k]) ||
                !summaryChoices(owner,plan).some(row=>RoomProviderMenu.approved(row,pair))) throw Error();
            return plan;
          };
          try {
            if (!(await verify())) return;
            const plan = await readPlan();
            if (!(await verify())) return;
            validate();
            const back = button('Back to prompt',()=>op.abort());
            const confirm = button('Summarize and send',async () => {
              if (confirm.disabled || !confirm.isConnected || !live() || !automatic()) return;
              confirm.disabled = true;
              try {
                if (!(await verify())) return;
                if (JSON.stringify(await estimate()) !== JSON.stringify(report) ||
                    JSON.stringify(await readPlan()) !== JSON.stringify(plan)) throw Error();
                if (!(await verify())) return;
                validate();
                if (!confirm.isConnected || !automatic()) throw Error();
                // Retain only the attempted cut in this tab for exact
                // retries. Every attempt requires a fresh confirmation.
                const cut = revision + '/' + plan.hash;
                if (proposal.sent && proposal.attemptedPlan !== cut) proposal.requestId = crypto.randomUUID();
                proposal.sent = true;
                proposal.attemptedPlan = cut;
                op.abort();
                submit.textContent = 'Summarizing and sending…';
                this.write(owner,'generate',{prompt:text,...pair,requestId:proposal.requestId,
                  autoCompact:{hash:plan.hash,share:true}});
              } catch { failed() }
            },'primary');
            form.hidden = true;
            modal('Review automatic summary',node('div','',form,
              automaticSummaryReview(owner,room,pair,text,plan,back,confirm)));
            back.focus({preventScroll:true});
          } catch { failed() }
        }));
        const heading = node('h3','',blocking ? 'Context review required' : 'Context is filling up');
        heading.tabIndex = -1;
        view.replaceChildren(heading,node('p','',report.estimatedTokens.toLocaleString()+' estimated tokens · '+
          (report.contextWindow-report.reserveTokens).toLocaleString()+' available'),
          muted(report.historyTokens.toLocaleString()+' in history · '+report.promptTokens.toLocaleString()+
            ' in this prompt. Excludes tools and attachments.'),
          muted(room.activeTasks ? 'Review older messages after pending turns finish. Your prompt is saved here.' :
            'Your prompt stays in this draft while you review.'),actions);
        heading.focus({preventScroll:true});
        view.scrollIntoView({block:'nearest'});
      } catch { failed() }
    };
    modal(previous ? 'Queue follow-up' : 'Ask model',form);
    if (!worker.value) worker.focus();
    else if (files) files.focus();
    else prompt.focus();
  }

  composer(room) {
    const key = this.draftKey(room);
    const prior = this.drafts.get(key);
    if (prior && room.entries.some(e => !e.inherited && e.requestId === prior.requestId)) this.drafts.delete(key);
    const input = node('textarea');
    input.id = 'vroom-message';
    input.autocomplete = 'off';
    input.spellcheck = false;
    input.value = this.drafts.get(key)?.message || '';
    input.setAttribute('aria-label','Vroom message');
    input.placeholder = data?.presentation && data.presentation.locale !== 'en' ?
      webText('pi.transcript.message','Message') + ' · ' + room.title : 'Add a message to ' + room.title + '…';
    input.maxLength = 4096;
    input.required = true;
    input.oninput = () => this.drafts.set(key,{message:input.value,requestId:crypto.randomUUID()});
    const post = data?.presentation?.locale === 'en' ? 'Post message' : webText('pi.transcript.send','Post message');
    const submit = node('button','primary',post,icon('M12 19V5m-6 6 6-6 6 6'));
    const hint = muted('');
    const form = node('form','room-composer',input,node('div','row',hint,submit));
    const suggest = () => canSummarize(product,room) && /^\/\S*$/.test(input.value) &&
      globalThis.VroomMentions.rank(input.value.slice(1),'compact') > 0;
    const insert = button('Insert /compact',() => {
      if (!form.isConnected || room !== this.current || !suggest()) return;
      input.value = '/compact ';
      input.focus();
      input.dispatchEvent(new Event('input'));
    },'link');
    input.after(insert);
    const describe = () => {
      insert.hidden = !suggest();
      const command = compactRequest(input.value);
      hint.textContent = command ? command.error || 'Private review · No message will be posted' :
        'Shared with product readers · 4,096 bytes max';
      submit.firstChild.textContent = command ? 'Review context' : post;
    };
    input.addEventListener('input',describe);
    describe();
    if (this.providers().length) submit.before(button('Ask model',() => this.ask(room),'room-ask-button'));
    input.onkeydown = e => {
      if (e.key === 'Escape' && !insert.hidden && acceptsRoomKey(e)) {
        e.preventDefault();
        insert.hidden = true;
        return;
      }
      const action = globalThis.VroomPanes.composer_key(e.key === 'Enter',e.ctrlKey,e.metaKey,
        e.shiftKey,e.altKey,e.repeat,e.isComposing,e.keyCode,e.defaultPrevented);
      if (!action) return;
      e.preventDefault();
      if (action === 2) form.requestSubmit();
    };
    form.onsubmit = e => {
      e.preventDefault();
      const command = compactRequest(input.value);
      if (command) {
        if (command.error) return tell(command.error,true);
        if (busy || dialog.open || !form.isConnected || room !== this.current || !canSummarize(product,room)) {
          return tell('Context review is unavailable for this Vroom.',true);
        }
        const prior = input.value;
        this.summarize(room,256,null,command).then(() => {
          if (!input.isConnected || input.value !== prior || !dialog.open || !$('.context-review')) return;
          this.drafts.delete(key);
          input.value = '';
          describe();
        });
        return;
      }
      const message = composerText(input);
      if (!message) {
        tell('Enter a message of 1 to 4,096 bytes.',true);
        return;
      }
      this.write(product,'message',{message,requestId:this.drafts.get(key)?.requestId || crypto.randomUUID()});
    };
    return form;
  }

  records(room,editable) {
    const records = node('section','room-records stack',node('h3','','Pinned records · ' + room.pins.length));
    const catalog = new Map(product.nodes.map(n => [n.id,n]));
    const pins = new Map(room.pins.map(pin => [pin.target,pin.hash]));
    for (const pin of room.pins) {
      const n = catalog.get(pin.target);
      const record = node('div','room-pin',node('div','',node('strong','',n?.title || pin.target),
        muted((n?.kind || 'Removed record') + ' · ' + short(pin.hash))));
      if (n?.hash !== pin.hash) record.firstChild.append(badge('stale'));
      else if (allow('vroom.handoff') && allow('context.get')) {
        record.append(copyButton('Copy ' + n.title + ' reference',recordAddress(room,pin.hash),true));
      }
      if (editable) {
        const unpin = button('Unpin',() => this.write(product,'unpin',{target:pin.target}),'link');
        unpin.setAttribute('aria-label','Unpin ' + (n?.title || pin.target));
        record.append(unpin);
      }
      records.append(record);
    }
    if (editable) {
      const picker = node('select');
      picker.id = 'vroom-record';
      for (const n of product.nodes) picker.add(new Option(n.kind + ' · ' + n.title,n.id));
      picker.value = defaultTarget().id;
      const fields = () => ({target:picker.value,hash:catalog.get(picker.value).hash});
      const pin = button('Pin record',() => this.write(product,'pin',fields()));
      const row = node('div','actions',pin);
      picker.onchange = () => {
        const {target,hash} = fields();
        pin.disabled = pins.get(target) === hash || (pins.size >= 64 && !pins.has(target));
        pin.textContent = pins.has(target) && pins.get(target) !== hash ? 'Update pin' : 'Pin record';
      };
      picker.onchange();
      if (allow('vroom.run')) row.append(button('Run context check',() => this.write(product,'submit',fields())));
      records.append(node('label','','Catalog record',picker),row);
    }
    if (allow('vroom.context') && pluginEnabled(product,'pi.context')) {
      const build = button('Build Vroom context',event => this.context(event.currentTarget),'primary');
      build.id = 'build-vroom-context';
      build.setAttribute('aria-haspopup','dialog');
      records.append(build,
        muted('Room messages enter the packet as untrusted text. Stale pins are excluded.'));
      if (room.compactedThrough) records.append(muted('Summarized through message ' + room.compactedThrough));
      if (canSummarize(product,room)) {
        const summarize = button('Summarize context',() => this.summarize(room));
        summarize.setAttribute('aria-haspopup','dialog');
        records.append(summarize);
      }
    }
    if (allow('vroom.handoff')) {
      records.append(button('Build handoff',() => new Handoff(room).edit()),
        muted('Turn selected references into a prompt for the next stage.'));
    }
    return records;
  }

  sleepingTask(item,task,owner) {
    const at = localTime(task.wakeAt);
    const status = node('p','room-wake');
    status.setAttribute('role','status');
    item.append(status,...taskFiles(task,this.current));
    if (task.prompt) item.append(node('details','',node('summary','','Review prompt'),node('p','body',task.prompt)));
    const actions = node('div','actions');
    const release = button('Release prompt',() => this.releasePrompt(task));
    release.setAttribute('aria-haspopup','dialog');
    const start = button('Start generation',() => this.run(task,task.released ? 6 : 3),'primary');
    const settle = button('Close expired hold',() => this.run(task,5));
    if (this.canWake(task)) {
      if (task.waitForRelease) actions.append(release);
      if (!this.supervised()) actions.append(start,settle);
    }
    if (owner) {
      actions.append(button('Abort generation',() => this.write(product,'abort',{taskId:task.id})));
      item.append(actions);
    }
    status.updateWake = now => {
      const state = wakeState(task,now);
      const message = ['Timing unavailable','','Scheduled for ' + at,'Ready to start · ' + at,
        'On hold' + (at ? ' · Release by ' + at : ' · No deadline'),
        'Release deadline passed · No model will run','Released · Ready to start'][state];
      if (status.textContent !== message) status.textContent = message;
      release.hidden = state !== 4;
      start.hidden = ![2,3,6].includes(state);
      start.disabled = state === 2;
      settle.hidden = state !== 5;
      return state === 2 || state === 4 ? task.wakeAt : 0;
    };
    status.updateWake(Date.now());
  }

  checks(room,editable) {
    const tasks = node('section','room-checks stack',node('h3','',
      room.tasks.some(t => t.kind === 'generation') ? 'Vroom tasks' : 'Context checks'));
    const actor = taskActor();
    const followed = new Set(room.tasks.map(t => t.waitingFor));
    const providers = this.providers();
    const receipts = new Set(room.entries.filter(e => !e.inherited && e.action === 'respond' && !turn(e)).map(e => e.taskId));
    for (const task of [...room.tasks].reverse()) {
      const generation = task.kind === 'generation';
      if (generation && task.status === 'sleeping') {
        const item = node('div','room-task',node('strong','',webText('pi.sessions.choiceModel','Model') + ' · ' + RoomProviderMenu.detail(task)));
        this.sleepingTask(item,task,editable && task.actor === actor);
        tasks.append(item);
        continue;
      }
      const active = ['pending','running'].includes(task.status);
      const waiting = waitingForAnswer(task);
      const retry = generation && task.status === 'pending' && task.retry;
      const poll = generation && active && task.deferred;
      const scheduled = retry || (poll && task.status === 'pending');
      const state = poll ? (retry ? 'Retrying reply check' : scheduled ? 'Waiting for reply' : 'Checking for reply') :
        retry ? (retry.reason === 'interrupted' ? 'Generation interrupted' : 'Temporary error') :
        generation && task.status === 'failed' ? generationIssue(task) : task.status;
      const label = waiting ? 'Waiting for previous answer' : task.readyRevision ? 'Follow-up ready' :
        ['predecessor_withdrawn','release_expired'].includes(task.reason) ? generationIssue(task) : state + ' · Attempt ' + task.attempt;
      const item = node('div','room-task',node('strong','',generation ? webText('pi.sessions.choiceModel','Model') + ' · ' + RoomProviderMenu.detail(task) : task.target),muted(label));
      if (scheduled) {
        const status = node('p',poll ? 'room-poll' : 'room-retry');
        status.dataset.at = generationDeadline(task);
        status.dataset.label = poll ? pollLabel(task) || 'Reply check' : 'Retry';
        status.setAttribute('role','status');
        item.append(status);
      } else if (poll && pollLabel(task)) item.append(muted(pollLabel(task)));
      if (generation) item.append(...taskFiles(task,room));
      if (generation && task.prompt && active) {
        item.append(node('details','',node('summary','','Review prompt'),node('p','body',task.prompt)));
      }
      if (generation && task.result?.model) {
        const r = task.result;
        item.append(muted(r.model + ' · ' + r.inputTokens + ' input tokens · ' + r.outputTokens + ' output tokens'));
        const notice = completionNotice(r,receipts.has(task.id));
        if (notice) item.append(node('p','room-completion',notice));
      } else if (task.result?.digest) {
        const r = task.result;
        item.append(muted(short(r.digest) + ' · ' + r.bytes + ' bytes · ' + r.evidenceCount + ' records · ' + r.omitted + ' omitted'));
      }
      // A background update can close the dialog as the parent finishes.
      // Keep unsent text local and available to copy without retargeting it.
      const approved = generation ? (!task.attachments || canAttachFiles(product)) &&
        providers.some(p => RoomProviderMenu.approved(p,task)) : allow('vroom.run');
      if (editable && approved && overflowOffer(product,room,task)) {
        const review = button('Review overflow recovery',()=> {
          if (review.isConnected) this.reviewOverflow(room,task);
        });
        review.setAttribute('aria-haspopup','dialog');
        item.append(node('div','actions',review));
      }
      if (editable && task.actor === actor && generation && (!active || !approved || followed.has(task.id)) && providers.length) {
        const key = this.draftKey(room,'generate',task.id);
        const draft = this.drafts.get(key);
        if (draft?.prompt.trim() && !room.tasks.some(t => t.id === draft.requestId)) {
          const note = node('details','',node('summary','','Unsent follow-up'),node('p','body',draft.prompt));
          note.append(button('Discard draft',() => { this.drafts.delete(key); note.remove() },'link'));
          item.append(note);
        }
      }
      if (editable && task.actor === actor && active) {
        const actions = node('div','actions');
        if (generation && approved && task.id && !followed.has(task.id)) {
          const follow = button('Queue follow-up',() => this.ask(room,task.id));
          follow.setAttribute('aria-haspopup','dialog');
          actions.append(follow);
        }
        if (followed.has(task.id)) item.append(muted('Stopping this task also withdraws its follow-ups.'));
        if (!waiting && !this.supervised() && approved && (task.status === 'pending' || Date.now() >= task.leaseUntil)) {
          const resume = button(poll ? 'Check for reply' : generation ? 'Resume generation' : 'Resume check',
            () => this.run(task),'room-resume');
          resume.disabled = !!scheduled;
          actions.append(resume);
        }
        actions.append(button(waiting ? 'Withdraw follow-up' : generation ? 'Abort generation' : 'Abort check',
          () => this.write(product,'abort',{taskId:task.id})));
        item.append(actions);
      }
      tasks.append(item);
    }
    return tasks;
  }

  scrollToEnd() {
    const room = this.current, log = this.scroll.log;
    if (!room || !log?.isConnected) return;
    const focused = document.activeElement === this.scroll.button;
    if (this.scroll.paged) {
      this.visible = this.pageSize;
      const entries = timelineEntries(room);
      this.replacePage(room,entries,entries.length);
    } else this.scroll.watch(log);
    if (focused) this.scroll.log.focus({preventScroll:true});
  }

  render() {
    this.liveRows?.clear();
    const room = this.current;
    if (this.follow && !this.follow.matches(room)) this.follow.stop();
    this.reader.stop();
    if (room && this.files?.address === roomAddress(room)) {
      this.scroll.stop();
      this.files.render(room);
      this.syncWorker();
      return;
    }
    this.files = null;
    board.setAttribute('aria-label',room ? 'Vroom workspace' : 'Product Vrooms');
    if (!room) {
      this.scroll.stop();
      this.detachWorker();
      const searching = document.activeElement.matches('.room-search input');
      const range = searching && [document.activeElement.selectionStart,document.activeElement.selectionEnd];
      board.replaceChildren(this.directory());
      if (searching) {
        const query = $('.room-search input');
        query.focus({preventScroll:true});
        query.setSelectionRange(...range);
      }
      return;
    }
    const previous = $('.vroom-workspace');
    const same = previous?.dataset.room === room.id && previous.dataset.product === room.product;
    const old = $('.vroom-log');
    const position = same ? this.scroll.capture() : undefined;
    const searchTarget = same && old.querySelector('.search-target');
    const focus = $('#vroom-message'), picker = $('#vroom-record');
    if (!same) this.visible = this.pageSize;
    const workspace = node('div','vroom-workspace');
    workspace.dataset.room = room.id;
    workspace.dataset.product = room.product;
    const copy = copyButton(roomText('copyRoom','Copy Vroom link'),roomAddress(room));
    copy.className = 'link';
    const heading = node('div','room-heading',button(roomText('backMap','Back to map'),() => this.back(product),'link'),
      node('span','',product.name),copy,node('span','',room.archived ? roomText('archived','Archived') : roomText('revision','Revision') + ' ' + room.revision));
    if (!room.archived && product.user && canReadRooms(product)) {
      const live = button(roomText('follow','Follow room'),() => {
        if (busy || !live.isConnected || room !== this.current) return;
        if (this.follow) return this.follow.stop();
        this.follow = new RoomFollow(room,product.user);
        live.setAttribute('aria-pressed','true');
        this.follow.check();
      },'link room-follow');
      live.title = 'Check for new activity every two seconds while this room is visible';
      live.setAttribute('aria-label',roomText('follow','Follow room'));
      live.setAttribute('aria-pressed',String(!!this.follow));
      heading.append(live);
    }
    this.detailControl(heading);
    addPluginSettings(heading,product);
    const title = node('div','row',node('h2','',room.title));
    const mark = sessionMark(room);
    if (mark) title.firstChild.prepend(mark);
    const warning = this.reader.warning(room);
    if (warning) title.append(warning);
    const writable = allow('vroom.write'), editable = writable && !room.archived;
    if (writable) title.append(this.settings(room));
    const entries = timelineEntries(room);
    const follow = !position || (position.follow && !position.moving);
    const end = position ? globalThis.VroomPanes.transcript_end(entries.length,position.total,
      position.first,position.end,this.pageSize,follow) : entries.length;
    if (!follow) this.visible = Math.max(this.visible,end - position.first);
    const transcript = this.timeline(room,entries,end);
    const jump = button(icon('M12 4v16m-7-7 7 7 7-7'),() => this.scrollToEnd(),'room-end');
    jump.title = 'Scroll to the end';
    jump.setAttribute('aria-label',jump.title);
    jump.onpointerdown = e => e.preventDefault();
    const dialogue = node('section','room-conversation',node('div','room-header',heading,title),transcript,jump);
    if (editable) dialogue.append(this.composer(room));
    else dialogue.append(node('div','room-readonly',muted(room.archived ? 'This Vroom is archived.' : 'Read-only access')));
    const files = button(icon(folderPath),() => {
      this.files = new LifecycleFiles(room);
      this.render();
    },'open-lifecycle');
    files.id = 'lifecycle-files';
    files.title = webText('pi.files.title','Files');
    files.append(roomText('lifecycle','Lifecycle files'),icon('m9 5 7 7-7 7'));
    const browse = button(icon(paths.comment),() => browseMessages(room),'browse-messages');
    browse.append('Browse messages');
    browse.setAttribute('aria-haspopup','dialog');
    const info = node('div','room-sidebar',files,browse,this.records(room,editable));
    if (room.tasks?.length) info.append(this.checks(room,editable));
    const links = node('div','actions',button('Product overview',() => this.back(product)));
    if (allow('case.get')) links.append(button('Cases',() => this.back(product,'decision')));
    if (allow('vroom.stats')) links.append(button('Metrics',() => this.metrics()));
    info.append(node('section','stack',node('h3','',product.name),muted(product.description),links));
    const entry = document.activeElement;
    workspace.append(dialogue,info);
    board.replaceChildren(workspace);
    this.syncWorker();
    if (same) {
      if (searchTarget) {
        const marker = transcript.querySelector('[data-entry-revision="' + searchTarget.dataset.entryRevision + '"]');
        if (marker) {
          marker.classList.add('search-target');
          marker.tabIndex = -1;
          if (entry === searchTarget) marker.focus({preventScroll:true});
        }
      }
      if (picker && $('#vroom-record') && product.nodes.some(n => n.id === picker.value)) {
        $('#vroom-record').value = picker.value;
        $('#vroom-record').onchange();
        if (entry === picker) $('#vroom-record').focus({preventScroll:true});
      }
      if (editable && entry === focus) {
        const input = $('#vroom-message');
        input.focus({preventScroll:true});
        input.setSelectionRange(focus.selectionStart,focus.selectionEnd,focus.selectionDirection);
        input.scrollTop = focus.scrollTop;
      }
      if (entry === old) transcript.focus({preventScroll:true});
      if (entry?.matches('.room-follow')) $('.room-follow')?.focus({preventScroll:true});
    } else board.scrollTop = 0;
    // A paused reader can be two pixels above the old end. Restore
    // against the whole new page so the browser cannot clamp that offset
    // to a shorter page while waiting for its preview frame.
    if (!follow) this.liveRows?.settle();
    this.scroll.watch(transcript,position);
  }
}
