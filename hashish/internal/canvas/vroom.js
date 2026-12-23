'use strict';

// Room projections come from the V host. Keep only the open transcript in
// memory, and never make a local message look like a committed entry.
class Vrooms {
  current = null;
  drafts = new Map();
  search = {};
  pageSize = 50;
  visible = this.pageSize;

  clear() {
    this.current = null;
    this.drafts.clear();
    this.search = {};
  }

  async read(p,id,force) {
    const summary = p?.vrooms?.find(s => s.id === id && s.product === p.id);
    if (!p?.permissions.includes('vroom.read') || !summary) return null;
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

  back(p,tab='overview') {
    generation++;
    this.current = null;
    mode = 'canvas';
    panel = 'details';
    choose(p,null,tab);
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

  roomLink(p,s) {
    const link = button(icon(paths.comment),() => this.open(p,s.id),'room-link');
    const meta = s.messageCount + (s.messageCount === 1 ? ' message' : ' messages') +
      ' · ' + s.pinCount + (s.pinCount === 1 ? ' pin' : ' pins') + ' · ' + stamp(s.updatedAt);
    link.append(node('span','',node('strong','',s.title),node('small','',meta)),icon('m9 5 7 7-7 7'));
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

  links(parent,p,rooms) {
    let offset = 0;
    const more = button('Show more Vrooms',() => {
      more.remove();
      append();
    },'link');
    const append = () => {
      for (const room of rooms.slice(offset,offset + this.pageSize)) parent.append(this.roomLink(p,room));
      offset += this.pageSize;
      if (offset < rooms.length) parent.append(more);
    };
    append();
  }

  directory() {
    // Index only the granted summaries already present in map.view. Typing
    // never fetches, searches, or caches another room's private transcript.
    const fold = value => value.normalize('NFKC').toLowerCase();
    const products = data.products.filter(p => p.permissions.includes('vroom.read')).map(p => ({
      p, name:fold(p.name + ' ' + p.id),
      rows:this.summaries(p).map(s => ({s,name:fold(s.title + ' ' + s.id)})),
    }));
    const query = node('input'), scope = node('select'), status = node('select');
    query.type = 'search';
    query.placeholder = 'Search product, Vroom or ID';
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
    const clear = button('Clear filters',() => {
      query.value = scope.value = status.value = '';
      update();
      query.focus();
    },'link');
    const update = () => {
      this.search = {query:query.value,product:scope.value,status:status.value};
      const terms = fold(query.value).trim().split(/\s+/).filter(Boolean);
      clear.hidden = !terms.length && !status.value && (!scope.value || scope.hidden);
      let matches = 0;
      list.replaceChildren();
      for (const {p,name,rows} of products) {
        if (scope.value && p.id !== scope.value) continue;
        const remaining = terms.filter(term => !name.includes(term));
        const rooms = rows.filter(row =>
          (!status.value || row.s.archived === (status.value === 'archived')) &&
          remaining.every(term => row.name.includes(term))).map(row => row.s);
        if (!rooms.length && (status.value || remaining.length)) continue;
        matches += rooms.length;
        const title = button(productIcon(p),() => this.back(p),'room-product');
        title.append(p.name);
        const heading = node('div','row',title);
        if (p.permissions.includes('vroom.write')) heading.append(this.newButton(p));
        const section = node('section','room-group',heading);
        this.links(section,p,rooms.filter(s => !s.archived));
        const archived = rooms.filter(s => s.archived);
        if (archived.length) {
          const archive = node('details','',node('summary','','Archived · ' + archived.length));
          archive.open = !!(terms.length || status.value);
          this.links(archive,p,archived);
          section.append(archive);
        }
        if (!rooms.length) section.append(muted('No conversations yet.'));
        list.append(section);
      }
      count.textContent = matches + (matches === 1 ? ' Vroom' : ' Vrooms');
      if (!list.childElementCount) list.append(node('p','empty','No Vrooms match these filters.'));
    };
    query.oninput = scope.onchange = status.onchange = update;
    update();
    return node('div','room-index',node('h2','','Product Vrooms'),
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

  timeline(room) {
    const transcript = node('div','vroom-log');
    transcript.setAttribute('aria-label','Vroom transcript');
    transcript.setAttribute('role','log');
    const first = Math.max(0,room.entries.length - this.visible);
    const generations = new Set(room.tasks?.filter(t => t.kind === 'generation').map(t => t.id));
    if (first) transcript.append(button('Load earlier entries · ' + first,() => {
      const before = transcript.scrollHeight - transcript.scrollTop;
      this.visible += this.pageSize;
      const replacement = this.timeline(room);
      transcript.replaceWith(replacement);
      replacement.scrollTop = replacement.scrollHeight - before;
    },'link'));
    for (const entry of room.entries.slice(first)) {
      if (['message','generate','respond'].includes(entry.action)) {
        const post = node('article','room-post');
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
    if (!room.archived && !room.messageCount && allow('vroom.write')) {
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
    const heading = node('div','room-heading',button('Back to map',() => this.back(product),'link'),
      node('span','',product.name),node('span','',room.archived ? 'Archived' : 'Revision ' + room.revision));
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
