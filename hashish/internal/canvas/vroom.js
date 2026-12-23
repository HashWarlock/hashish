'use strict';

// A Vroom address names a record. Neither the local listener address nor
// its session fragment belongs in a link, reference, or handoff recipe.
const roomAddress = room => 'vroom://' + room.product + '/' + room.id;
const entryAddress = (room,entry) => roomAddress(entry.inherited ?
  {product:room.product,id:entry.sourceId} : room) + '/entry/' + entry.revision;
const recordAddress = (room,hash) => roomAddress(room) + '/record/' + hash.slice(7);
const turn = entry => ['message','generate','respond'].includes(entry.action);
const canReadRooms = p => p?.permissions.includes('map.view') && p.permissions.includes('vroom.read');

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
  const products = data.products.filter(canReadRooms);
  if (!products.length) return;
  // The dashboard's keyboard controls are inactive under a modal. Never
  // leave the browser listening after the user moves into message search.
  dashboardView.view?.stopVoice();
  const roomIds = list => new Map(list.filter(canReadRooms).map(p =>
    [p.id,new Set((p.vrooms || []).filter(s => s.product === p.id).map(s => s.id))]));
  let readable = roomIds(products);
  const limit = 36;
  const input = node('input'), scope = node('select'), results = node('ul','message-results');
  input.id = 'message-search';
  input.type = 'search';
  input.placeholder = 'Find text in Vroom messages';
  input.autocomplete = 'off';
  input.spellcheck = false;
  input.setAttribute('aria-label','Search message text');
  scope.id = 'message-search-product';
  scope.setAttribute('aria-label','Search messages in product');
  scope.add(new Option('All readable products',''));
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
      (more ? ' shown. Narrow your search for more precise results.' : '') : failed ? '' : 'No messages found.';
    if (failed) status.append(node('span','',found.length ? 'Some products are unavailable.' : 'Search unavailable.'),
      button('Retry',schedule,'link'));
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
      status.textContent = 'Searching…';
      controller = new AbortController();
      timer = setTimeout(search,200,query,controller.signal);
    }
  }
  input.oninput = scope.onchange = schedule;
  input.oncompositionend = schedule;
  input.onkeydown = e => {
    if (e.isComposing || !['Enter','ArrowDown'].includes(e.key)) return;
    const first = results.querySelector('.message-result');
    if (!first) return;
    e.preventDefault();
    if (e.key === 'Enter') first.click();
    else first.focus();
  };
  results.onkeydown = e => {
    if (!['ArrowDown','ArrowUp'].includes(e.key)) return;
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
  modal('Search messages',view);
  input.focus();
}

// A workbench exists only for the lifetime of its dialog. Selection is local.
// Resolution, authorization, guidance and rendering belong to the V host.
class Handoff {
  sources = new Map();
  selected = new Map();

  constructor(room) {
    this.room = room;
    for (const p of data.products) {
      if (!p.permissions.includes('vroom.handoff') || !p.permissions.includes('vroom.read')) continue;
      for (const s of vrooms.summaries(p)) this.sources.set(roomAddress(s),{p,s});
    }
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
    try { result = await request(tool,tool === 'vroom.read' ? {id:args.id} : args,p.id) }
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
    const stage = select('stage','Choose stage',['plan','design','build','verify','release','operate','respond']);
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
      const match = /^(vroom:\/\/[^/]+\/[^/]+)\/(summary|entry|record|context)\/(.+)$/.exec(uri);
      const origin = match && this.sources.get(match[1]);
      if (!origin || uri.includes(key)) return error('Choose a source or paste an exact reference from an accessible Vroom.');
      const [,address,kind,value] = match;
      const {p,s} = origin;
      const revision = address === roomAddress(room) ? room.revision : s.revision;
      const digestValid = kind === 'context' ? /^[0-9a-f]{64}(\/[a-zA-Z0-9_-]{1,64}){1,8}$/.test(value)
        : /^[0-9a-f]{64}$/.test(value);
      if (kind === 'record' || kind === 'context' ? !p.permissions.includes('context.get') || !digestValid
          : !/^[1-9][0-9]{0,9}$/.test(value) || Number(value) > revision) {
        return error('Use an available record hash or a valid entry or summary revision.');
      }
      const label = pasted ? kind + ' · ' + s.title : choice.selectedOptions[0].text;
      this.selected.set(uri,p.name + ' · ' + label);
      manual.value = '';
      show();
    };
    manual.onkeydown = e => {
      if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); add() }
    };
    const earlier = button('Show earlier messages',null,'link');
    const picker = node('div','reference-picker',node('label','','Reference',choice),node('span'));
    choice.onchange = () => picker.lastChild.replaceWith(copyButton('Copy reference',choice.value,true));
    const populate = (p,other) => {
      const uri = roomAddress(other);
      choice.replaceChildren(new Option('Room summary · Revision ' + other.revision,uri + '/summary/' + other.revision));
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
        node('label','','Source Vroom',source),picker,earlier,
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

// Room projections come from the V host. Keep only the open transcript in
// memory, and never make a local message look like a committed entry.
class Vrooms {
  current = null;
  drafts = new Map();
  search = {};
  mapped = false;
  pageSize = 50;
  visible = this.pageSize;

  clear() {
    this.current = null;
    this.drafts.clear();
    this.search = {};
    this.mapped = false;
  }

  async read(p,id,force) {
    const summary = p?.vrooms?.find(s => s.id === id && s.product === p.id);
    if (!canReadRooms(p) || !summary) return null;
    if (!force && this.current?.product === p.id && this.current.id === id &&
        this.current.revision === summary.revision) return this.current;
    const room = await request('vroom.read',{id},p.id);
    if (room.product !== p.id || room.id !== id || room.revision < summary.revision) {
      throw Error('Could not confirm the current Vroom revision.');
    }
    return room;
  }

  open(p,id) {
    filters.reset();
    return refresh({},false,null,{product:p.id,id});
  }

  async openEntry(p,id,revision) {
    // Re-read both grants and the full source. A fork can contain several
    // inherited turns with the same revision as a local message.
    await this.open(p,id);
    const room = this.current;
    if (!data) return;
    const index = room?.product === p.id && room.id === id ?
      room.entries.findIndex(e => !e.inherited && turn(e) && e.revision === revision) : -1;
    if (index < 0) return tell('This message is no longer available.',true);
    if (index < room.entries.length - this.visible) {
      this.visible = this.pageSize;
      const end = Math.min(room.entries.length,index + Math.ceil(this.pageSize / 2));
      $('.vroom-log').replaceWith(this.timeline(room,end));
    }
    const post = $('.vroom-log [data-entry-revision="' + revision + '"]');
    post.classList.add('search-target');
    post.tabIndex = -1;
    post.focus({preventScroll:true});
    post.scrollIntoView({block:'center'});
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
          $('#problem').textContent = 'Enter a title of 1 to 160 bytes.';
          return;
        }
        const fields = {title};
        if (fork) Object.assign(fields,{sourceId:room.id,sourceRevision:room.revision});
        if (create || fork) Object.assign(fields,{id:crypto.randomUUID(),revision:0});
        this.write(p,action,fields);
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
      reset:['Reset context','Keep the transcript, clear pinned records and start a new context after this point.'],
      archive:['Archive Vroom','Keep this conversation available to read. Restore the Vroom to post more messages.'],
      restore:['Restore Vroom','Return the conversation to the active Vrooms for this product.'],
    }[action];
    modal(name,node('div','stack',node('strong','',this.current.title),node('p','',text),
      button(name,() => this.write(product,action),'primary')));
  }

  async write(p,action,fields={}) {
    if (busy) return;
    const room = this.current;
    const generating = action === 'generate';
    const args = {id:room?.id,revision:room?.revision,requestId:crypto.randomUUID(),...fields};
    if (!generating) args.action = action;
    let problem = '', saved = false;
    lock(true);
    try {
      const receipt = await request(generating ? 'vroom.generate' : 'vroom.write',args,p.id);
      if (receipt.id !== args.id) throw Error('Vroom update could not be confirmed.');
      saved = true;
      if (action === 'submit' || generating) {
        if (!receipt.taskId) throw Error('Could not confirm the queued task.');
        await request('vroom.run',{id:args.id,taskId:receipt.taskId},p.id);
      }
    } catch (err) {
      problem = err.message;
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
    const committed = this.current?.entries.some(e => !e.inherited && e.requestId === args.requestId);
    if (generating) {
      if (saved || committed) {
        this.drafts.delete(this.draftKey(room,'generate'));
        this.scrollToEnd();
        if (problem && !this.current?.entries.some(e => e.action === 'respond' && e.taskId === args.requestId)) {
          tell('Prompt queued. Review the task status before resuming.',true);
        }
      } else if (this.current?.id === room.id && !this.current.archived && this.providers().length &&
          this.drafts.get(this.draftKey(room,'generate'))?.requestId === args.requestId) {
        this.ask(this.current);
        $('#problem').textContent = 'Review the current revision before retrying. ' + problem;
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

  async run(task) {
    if (busy) return;
    let problem;
    lock(true);
    try {
      await request('vroom.run',{id:this.current.id,taskId:task.id});
    } catch (err) { problem = err.message }
    finally { lock(false) }
    await refresh();
    if (data && problem) tell(problem,true);
  }

  async report(tool,args,title,render) {
    if (busy) return;
    let problem;
    lock(true);
    try {
      const packet = await request(tool,args);
      if (packet.product !== product.id) throw Error('Could not confirm the product.');
      const view = render(packet);
      view.append(node('details','',node('summary','','Full report'),node('pre','',JSON.stringify(packet,null,2))));
      modal(title,view);
    } catch (err) { problem = err.message }
    finally { lock(false) }
    if (problem) {
      await refresh();
      if (data) tell(problem,true);
    }
  }

  context() {
    const {id,revision} = this.current;
    return this.report('vroom.context',{id,revision},'Vroom context',packet => {
      if (packet.id !== id || packet.revision !== revision) {
        throw Error('Could not confirm this context revision.');
      }
      const view = node('div','stack',
        node('h3','',this.current.title),
        muted(product.name + ' · Revision ' + revision + ' · ' + packet.bytes + ' bytes · ' + short(packet.digest)),
        muted(packet.evidence.length + ' evidence records · ' + packet.rules.length + ' rules · ' + packet.entries.length + ' messages'));
      if (packet.omitted || packet.omittedEntries || packet.omittedRules) {
        view.append(muted('Omitted · ' + packet.omitted + ' evidence records · ' +
          packet.omittedRules + ' rules · ' + packet.omittedEntries + ' messages'));
      }
      if (packet.staleCount) view.append(muted('Stale pins excluded · ' + packet.staleCount));
      for (const stale of packet.stale) view.append(node('p','stale','Excluded stale pin · ' + stale));
      if (packet.entries.length) {
        view.append(node('div','eyebrow','Untrusted room messages'));
        for (const entry of packet.entries) view.append(node('p','body',entry.message));
      }
      if (packet.evidence.length) view.append(node('div','eyebrow','Product evidence'));
      for (const e of packet.evidence) view.append(fact(e.title || e.id,e.snippet || e.id));
      return view;
    });
  }

  metrics() {
    return this.report('vroom.stats',{},'Vroom metrics',({storage,operations,usage}) => {
      const counter = (label,value) => node('div','',node('dt','',label),node('dd','',value));
      const view = node('div','stack',node('h3','',product.name + ' · Product storage'),
        muted(storage.objects + ' objects · ' + storage.commits + ' commits · ' + storage.versions + ' versions'),
        muted(storage.liveBytes + ' live bytes · ' + storage.storedBytes + ' bytes including history'),
        node('h3','','Your model usage'),
        muted('Only responses to your prompts across this product’s Vrooms are counted.'),
        node('dl','room-usage',counter('Responses',usage.responses),counter('Input tokens',usage.inputTokens),
          counter('Output tokens',usage.outputTokens)),
        node('h3','','Your operations'),muted('Latency percentiles are in milliseconds.'));
      if (!operations.length) view.append(muted('No completed operations yet.'));
      else {
        const headings = ['Action','Calls','Failed','Denied','p50','p95','p99'];
        const table = node('table','room-metrics',
          node('thead','',node('tr','',...headings.map(name => node('th','',name)))));
        const body = node('tbody');
        for (const op of operations) {
          const values = [op.completed,op.failure,op.denied,op.p50Ms,op.p95Ms,op.p99Ms];
          body.append(node('tr','',node('th','',op.action.replace(/^vroom\./,'')),...values.map(n => node('td','',n))));
        }
        table.append(body);
        view.append(node('div','room-metrics-scroll',table));
      }
      return view;
    });
  }

  newButton(p) {
    const add = button(icon('M12 5v14M5 12h14'),() => this.titleForm(p),'primary new-vroom');
    add.append('New Vroom');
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
    link.append(node('span','',node('strong','',s.title),node('small','',mapped ? meta : meta + ' · ' + stamp(s.updatedAt))));
    if (!mapped) link.append(icon('m9 5 7 7-7 7'));
    link.dataset.room = s.id;
    return link;
  }

  preview(p) {
    const rooms = this.summaries(p);
    const heading = node('div','row',node('h3','','Vrooms · ' + rooms.length));
    if (p.permissions.includes('vroom.write')) heading.append(this.newButton(p));
    const list = node('section','room-preview',heading);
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
      if (s.archived) label.prepend(node('small','room-archived','Archived'));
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
    status.add(new Option('Archived','archived'));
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
      if (e.key !== 'Enter' || e.isComposing) return;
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

  settings(room) {
    const actions = node('div','actions');
    if (room.archived) actions.append(button('Restore',() => this.confirm('restore')));
    else {
      actions.append(button('Rename',() => this.titleForm(product,'rename')),
        button('Fork',() => this.titleForm(product,'fork')));
      if (room.activeTasks) actions.append(muted('Finish or abort active tasks before resetting or archiving.'));
      else actions.append(button('Reset context',() => this.confirm('reset')),button('Archive',() => this.confirm('archive')));
    }
    return node('details','vroom-settings',node('summary','','Manage'),actions);
  }

  timeline(room,end = room.entries.length) {
    const transcript = node('div','vroom-log');
    transcript.setAttribute('aria-label','Vroom transcript');
    transcript.setAttribute('role','log');
    const first = Math.max(0,end - this.visible);
    const generations = new Set(room.tasks?.filter(t => t.kind === 'generation').map(t => t.id));
    if (first) transcript.append(button('Load earlier entries · ' + first,() => {
      const before = transcript.scrollHeight - transcript.scrollTop;
      this.visible += this.pageSize;
      const replacement = this.timeline(room,end);
      transcript.replaceWith(replacement);
      replacement.scrollTop = replacement.scrollHeight - before;
    },'link'));
    for (const entry of room.entries.slice(first,end)) {
      if (turn(entry)) {
        const post = node('article','room-post');
        if (!entry.inherited) post.dataset.entryRevision = entry.revision;
        if (entry.action === 'respond') {
          post.classList.add('room-response');
          post.append(node('div','byline',node('strong','','Assistant · ' + entry.model),entry.provider + ' · ' + stamp(entry.at)),
            muted('Untrusted model output'));
        } else {
          post.append(byline(entry.actor,entry.at));
          if (entry.action === 'generate') {
            post.classList.add('room-generation');
            post.append(muted('Prompt to ' + entry.provider));
          }
        }
        post.append(node('p','body',entry.message));
        if (allow('vroom.handoff')) {
          post.firstChild.append(copyButton('Copy entry ' + entry.revision + ' reference',entryAddress(room,entry),true));
        }
        if (entry.inherited) post.append(muted('From original Vroom'));
        transcript.append(post);
      } else {
        const title = (generations.has(entry.taskId) ? {
          claim:'Started generation',fail:'Generation failed',abort:'Aborted generation',
        } : {
          create:'Created the Vroom',fork:'Forked the conversation',rename:'Renamed the Vroom',
          archive:'Archived the Vroom',restore:'Restored the Vroom',reset:'Started a new context',
          pin:'Pinned a record',unpin:'Removed a pin',submit:'Queued a check',abort:'Aborted a check',
          claim:'Started a check',complete:'Completed a check',fail:'Check failed',
        })[entry.action] || entry.action;
        const item = entry.title || entry.target;
        transcript.append(node('div','room-event',icon(entry.action === 'pin' ? paths.link : paths.check),
          node('span','',title + (item ? ' · ' + item : '')),byline(entry.actor,entry.at)));
      }
    }
    if (end < room.entries.length) {
      transcript.append(button('Load later entries · ' + (room.entries.length - end),() => {
        const next = Math.min(room.entries.length,end + this.pageSize);
        this.visible = next - first;
        const top = transcript.scrollTop;
        const replacement = this.timeline(room,next);
        transcript.replaceWith(replacement);
        replacement.scrollTop = top;
      },'link'));
    } else if (!room.archived && !room.messageCount && allow('vroom.write')) {
      transcript.append(node('div','room-prompt',icon(paths.comment),node('h3','','Start the conversation'),
        muted('Describe the outcome you need, then pin relevant catalog records.')));
    }
    return transcript;
  }

  draftKey(room,action='message') {
    return JSON.stringify([product.user,room.product,room.id,action]);
  }

  providers() {
    return allow('vroom.generate') ? product.providers || [] : [];
  }

  ask(room) {
    const providers = this.providers();
    if (busy || !providers.length || room.archived) return;
    const key = this.draftKey(room,'generate');
    const draft = this.drafts.get(key);
    const worker = node('select'), description = muted(''), prompt = node('textarea');
    worker.id = 'vroom-provider';
    worker.required = true;
    worker.add(new Option('Choose a provider',''));
    for (const p of providers) worker.add(new Option(p.name,p.name));
    // Never redirect a draft to another worker when approval changes.
    if (draft) worker.value = providers.some(p => p.name === draft.provider) ? draft.provider : '';
    else if (providers.length === 1) worker.value = providers[0].name;
    const describe = () => {
      description.textContent = providers.find(p => p.name === worker.value)?.description || '';
      description.hidden = !description.textContent;
    };
    describe();
    prompt.id = 'vroom-prompt';
    prompt.required = true;
    prompt.rows = 4;
    prompt.maxLength = 4096;
    prompt.value = draft?.prompt || '';
    prompt.placeholder = 'Ask about this product or the pinned records…';
    const remember = () => {
      const value = {provider:worker.value,prompt:prompt.value,requestId:crypto.randomUUID()};
      this.drafts.set(key,value);
      return value;
    };
    worker.onchange = () => { describe(); remember() };
    prompt.oninput = remember;
    const submit = node('button','primary','Generate response');
    const form = node('form','form room-ask',
      muted(product.name + ' · ' + room.title + ' · Revision ' + room.revision),
      node('label','','Provider',worker),description,node('label','','Prompt',prompt),
      node('p','room-disclosure','The selected worker receives your prompt and a bounded context packet. Your prompt and the response are shared with product readers.'),
      node('div','row',muted('4,096 bytes max'),submit));
    form.onsubmit = e => {
      e.preventDefault();
      const text = prompt.value.trim();
      if (!text || new TextEncoder().encode(text).length > 4096) {
        $('#problem').textContent = 'Enter a prompt of 1 to 4,096 bytes.';
        return;
      }
      const provider = worker.value;
      if (!this.providers().some(p => p.name === provider)) return;
      const current = this.drafts.get(key);
      const {requestId} = current?.prompt === prompt.value && current.provider === provider ? current : remember();
      submit.textContent = 'Generating…';
      this.write(product,'generate',{prompt:text,provider,requestId});
    };
    modal('Ask model',form);
    (worker.value ? prompt : worker).focus();
  }

  composer(room) {
    const key = this.draftKey(room);
    const prior = this.drafts.get(key);
    if (prior && room.entries.some(e => !e.inherited && e.requestId === prior.requestId)) this.drafts.delete(key);
    const input = node('textarea');
    input.id = 'vroom-message';
    input.value = this.drafts.get(key)?.message || '';
    input.setAttribute('aria-label','Vroom message');
    input.placeholder = 'Add a message to ' + room.title + '…';
    input.maxLength = 4096;
    input.required = true;
    input.oninput = () => this.drafts.set(key,{message:input.value,requestId:crypto.randomUUID()});
    const submit = node('button','primary','Post message',icon('M12 19V5m-6 6 6-6 6 6'));
    const form = node('form','room-composer',input,node('div','row',muted('Shared with product readers · 4,096 bytes max'),submit));
    if (this.providers().length) submit.before(button('Ask model',() => this.ask(room),'room-ask-button'));
    input.onkeydown = e => {
      if (e.key === 'Enter' && (e.ctrlKey || e.metaKey) && !e.isComposing) {
        e.preventDefault();
        form.requestSubmit();
      }
    };
    form.onsubmit = e => {
      e.preventDefault();
      const message = input.value.trim();
      if (!message || new TextEncoder().encode(message).length > 4096) {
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
    if (allow('vroom.context')) {
      records.append(button('Build Vroom context',() => this.context(),'primary'),
        muted('Room messages enter the packet as untrusted text. Stale pins are excluded.'));
    }
    if (allow('vroom.handoff')) {
      records.append(button('Build handoff',() => new Handoff(room).edit()),
        muted('Turn selected references into a prompt for the next stage.'));
    }
    return records;
  }

  checks(room,editable) {
    const tasks = node('section','room-checks stack',node('h3','',
      room.tasks.some(t => t.kind === 'generation') ? 'Vroom tasks' : 'Context checks'));
    const actor = product.capabilities?.agents?.[0]?.name + '@' + product.user;
    for (const task of [...room.tasks].reverse()) {
      const generation = task.kind === 'generation';
      const item = node('div','room-task',node('strong','',generation ? 'Model · ' + task.provider : task.target),
        muted(task.status + ' · Attempt ' + task.attempt));
      if (generation && task.prompt && ['pending','running'].includes(task.status)) {
        item.append(node('details','',node('summary','','Review prompt'),node('p','body',task.prompt)));
      }
      if (generation && task.result?.model) {
        const r = task.result;
        item.append(muted(r.model + ' · ' + r.inputTokens + ' input tokens · ' + r.outputTokens + ' output tokens'));
      } else if (task.result?.digest) {
        const r = task.result;
        item.append(muted(short(r.digest) + ' · ' + r.bytes + ' bytes · ' + r.evidenceCount + ' records · ' + r.omitted + ' omitted'));
      }
      if (editable && task.actor === actor && ['pending','running'].includes(task.status)) {
        const actions = node('div','actions');
        const approved = generation ? this.providers().some(p => p.name === task.provider) : allow('vroom.run');
        if (approved && (task.status === 'pending' || Date.now() >= task.leaseUntil)) {
          actions.append(button(generation ? 'Resume generation' : 'Resume check',() => this.run(task)));
        }
        actions.append(button(generation ? 'Abort generation' : 'Abort check',() => this.write(product,'abort',{taskId:task.id})));
        item.append(actions);
      }
      tasks.append(item);
    }
    return tasks;
  }

  scrollToEnd() {
    const log = $('.vroom-log');
    if (log) log.scrollTop = log.scrollHeight;
  }

  render() {
    const room = this.current;
    board.setAttribute('aria-label',room ? 'Vroom workspace' : 'Product Vrooms');
    if (!room) {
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
    const oldTop = old?.scrollTop;
    const bottom = !same || old.scrollHeight - old.scrollTop - old.clientHeight < 16;
    const focus = $('#vroom-message'), picker = $('#vroom-record');
    if (!same) this.visible = this.pageSize;
    const workspace = node('div','vroom-workspace');
    workspace.dataset.room = room.id;
    workspace.dataset.product = room.product;
    const copy = copyButton('Copy Vroom link',roomAddress(room));
    copy.className = 'link';
    const heading = node('div','room-heading',button('Back to map',() => this.back(product),'link'),
      node('span','',product.name),copy,node('span','',room.archived ? 'Archived' : 'Revision ' + room.revision));
    const title = node('div','row',node('h2','',room.title));
    const writable = allow('vroom.write'), editable = writable && !room.archived;
    if (writable) title.append(this.settings(room));
    const transcript = this.timeline(room);
    const dialogue = node('section','room-conversation',node('div','room-header',heading,title),transcript);
    if (editable) dialogue.append(this.composer(room));
    else dialogue.append(node('div','room-readonly',muted(room.archived ? 'This Vroom is archived.' : 'Read-only access')));
    const info = node('div','room-sidebar',this.records(room,editable));
    if (room.tasks?.length) info.append(this.checks(room,editable));
    const links = node('div','actions',button('Product overview',() => this.back(product)));
    if (allow('case.get')) links.append(button('Cases',() => this.back(product,'decision')));
    if (allow('vroom.stats')) links.append(button('Metrics',() => this.metrics()));
    info.append(node('section','stack',node('h3','',product.name),muted(product.description),links));
    const entry = document.activeElement;
    workspace.append(dialogue,info);
    board.replaceChildren(workspace);
    if (same) {
      if (picker && $('#vroom-record') && product.nodes.some(n => n.id === picker.value)) {
        $('#vroom-record').value = picker.value;
        $('#vroom-record').onchange();
      }
      if (editable && entry === focus) {
        const input = $('#vroom-message');
        input.focus({preventScroll:true});
        input.setSelectionRange(focus.selectionStart,focus.selectionEnd);
      }
    } else board.scrollTop = 0;
    if (bottom) this.scrollToEnd();
    else transcript.scrollTop = oldTop;
  }
}
