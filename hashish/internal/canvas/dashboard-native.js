'use strict';

// Build tiles from the same authorized snapshot used by the product map.
// No room transcript, case message, comment or connector URL is needed.
class NativeDashboard {
  destroy() {
    this.view?.destroy();
    this.view = null;
    this.host?.remove();
    this.host = null;
    this.ids = null;
  }

  render() {
    board.setAttribute('aria-label','Product dashboard');
    const host = this.host ||= node('div');
    const live = () => host.isConnected && this.host === host && mode === 'dashboard';
    const open = (id,productId,section,roomId) => {
      if (!live() || busy || !this.ids.has(id)) return;
      const p = productFor(productId);
      if (roomId) return vrooms.open(p,roomId);
      if (section === 'rooms') {
        vrooms.search = {product:p.id,status:'active'};
        $('#rooms').click();
      } else vrooms.back(p,'overview',section);
    };
    const tiles = this.tiles(open,live);
    this.ids = new Set(tiles.map(t => t.id));
    if (this.view) {
      this.view.update(tiles);
      return;
    }
    host.id = 'dashboard-host';
    board.replaceChildren(host);
    board.scrollTop = 0;
    const preferences = async (tool,args) => {
      if (!live()) throw Error('Dashboard closed');
      let result;
      try {
        result = await request(tool,args);
      } catch (error) {
        // Recheck every grant on failure. The renderer reconciles a stale
        // revision by asking for the latest personal layout.
        if (live() && args.view!=='shortcuts' && error.message !== 'Dashboard revision conflict' && !(tool==='dashboard.read' && args.view==='panes')) await refresh({},true);
        throw error;
      }
      if (!live()) throw Error('Dashboard closed');
      return result;
    };
    this.view = new window.VroomTabDashboard(host,{
      title:'Product dashboard', subtitle:'Vroom', closeLabel:'Back to map', tiles,
      models:new RoomProviderMenu(live),
      onClose:() => { if (live()) $('#canvas').click() },
      read:() => preferences('dashboard.read',{}),
      keysAllowed:() => live() && !!data?.personalDetail,
      readKeys:() => preferences('dashboard.read',{view:'shortcuts'}),
      saveKey:(revision,command,key) => preferences('dashboard.save',{view:'shortcuts',revision,command,key}),
      tabsAllowed:() => live() && data.products.every(p=>!p.tabsDisabled),
      readGroups:() => preferences('dashboard.read',{view:'panes'}),
      editGroup:(revision,edit) => preferences('dashboard.save',{view:'panes',revision,edit}),
      save:({revision,theme,tiles}) => {
        if (!live() || tiles.some(t => !this.ids.has(t.id))) throw Error('Dashboard selection changed');
        return preferences('dashboard.save',{revision,theme,tiles:tiles.map(({id,size,pane}) =>
          pane === undefined ? {id,size} : {id,size,pane})});
      },
    });
  }

  tiles(open,live) {
    const products = [], metrics = [], conversations = [];
    const item = (name,value) => ({name,value:String(value)});
    const count = (n,noun) => n + ' ' + noun + (n === 1 ? '' : 's');
    for (const p of data.products) {
      if (!p.permissions.includes('map.view')) continue;
      const productId = p.id;
      const readable = p.permissions.includes('context.get');
      const group = kind => p.nodes.filter(n => n.kind === kind);
      const components = group('component'), chats = group('chat'), integrations = group('integration');
      const traits = group('trait'), rules = group('rule');
      const agents = p.capabilities?.agents || [];
      const skills = agents.flatMap(a => a.skills);
      const tools = [...new Set(skills.flatMap(s => s.tools))];
      const productItems = [item('Owner',p.owner || 'Unassigned'), item('Components',components.length),
        item('Active rules',rules.length)];
      const metric = (kind,title,value,unit,detail,items,section = kind) => {
        const id = 'metric:' + productId + ':' + kind;
        if (String(value) === '1' && unit.endsWith('s')) unit = unit.slice(0,-1);
        const windowColumns = {
          cases:['Case','Status'],components:['Component','Type'],connectors:['Connector','Provider'],
          standards:['Standard','Type'],agents:['Agent','Skills'],skills:['Skill','Tools'],
          tools:['Name','Type'],rooms:['Vroom','Messages']
        }[kind];
        const tile = {id,kind,title,subtitle:p.name,value:String(value),unit,detail,items,windowColumns,windowNote:p.name,
          open:() => open(id,productId,section),openLabel:'View ' + title.toLowerCase()};
        metrics.push(tile);
        return tile;
      };
      if (p.permissions.includes('case.get')) {
        const rows = data.index.items.filter(c => c.product === productId);
        const bars = ['Open','Decided','Closed'].map(name => ({
          name,value:rows.filter(c => c.status === name.toLowerCase()).length,
        }));
        const total = rows.length + (data.index.truncated ? '+' : '');
        const tile = metric('cases','Cases',total,'cases',data.index.truncated ?
          'Counts cover the first 500 cases in the index.' : bars.map(b => b.value + ' ' + b.name.toLowerCase()).join(' · '),
          bars.map(b => item(b.name,b.value)));
        if (rows.length) tile.bars = bars;
        tile.windowRows = rows.map(c=>({name:c.title,value:c.status,tone:c.status==='open'?'warn':''}));
        if (data.index.truncated) tile.windowNote = p.name+' · First 500 cases in the index';
        productItems.push(item('Cases',total));
      }
      metric('components','Components',components.length,'components','Components in the product catalog.',
        components.map(c => item(c.title,readable && (c.language || c.componentKind) || c.kind)));
      metric('connectors','Connectors',chats.length + integrations.length,'connectors',
        count(chats.length,'chat') + ' · ' + count(integrations.length,'integration'),
        [...chats,...integrations].map(c => item(c.title,readable && c.provider || c.kind)),'chats');
      metric('standards','Standards',traits.length + rules.length,'records',
        count(rules.length,'active rule') + ' · ' + count(traits.length,'trait'),
        [...rules,...traits].map(n => item(n.id.slice(n.kind.length + 1),n.kind)));
      metric('agents','Agents',agents.length,'agents','Agents in your approved map session.',
        agents.map(a => item(a.name,count(a.skills.length,'skill'))));
      metric('skills','Skills',skills.length,'skills','Skills available to your selected agent.',
        skills.map(s => item(s.name,count(s.tools.length,'tool'))),'agents');
      metric('tools','Tools',tools.length,'tools','Distinct tools used by your approved skills.',
        tools.map(name => item(name,'Tool')),'agents');
      if (p.permissions.includes('vroom.read')) {
        const rooms = vrooms.summaries(p).filter(s => !s.archived);
        productItems.push(item('Active Vrooms',rooms.length));
        metric('rooms','Vrooms',rooms.length,'active Vrooms','Open conversations in ' + p.name + '.',
          rooms.map(s => ({...item(s.title,count(s.messageCount,'message')),sessionMark:() => sessionMark(s)})));
        const choices = ['vroom.write','vroom.run','vroom.generate'].every(name => p.permissions.includes(name))
          ? RoomProviderMenu.choices(p.providers) : [];
        for (const room of rooms) {
          const id = 'room:' + productId + ':' + room.id;
          const models = choices.length ? {product:productId,id:room.id,revision:room.revision,user:p.user,
            choices,tools:canAttachFiles(p)} : null;
          conversations.push({id,kind:'room',keepMounted:true,title:room.title,subtitle:p.name,value:String(room.messageCount),models,
            compact:canSummarize(p,room) ? command => {
              if (live() && this.ids.has(id)) return vrooms.compactFromTile(p,room,command);
            } : null,
            sessionMark:() => sessionMark(room),
            unit:room.messageCount === 1 ? 'message' : 'messages',detail:'Updated ' + stamp(room.updatedAt),
            windowColumns:['Vroom','Value'],windowNote:p.name,
            windowRows:[item('Last updated',stamp(room.updatedAt)),item('Revision',room.revision),
              item('Pinned records',room.pinCount)],
            items:[item('Revision',room.revision),item('Pinned records',room.pinCount)],
            open:() => open(id,productId,'rooms',room.id),openLabel:'Open Vroom'});
        }
      }
      const id = 'product:' + productId;
      const bars = [
        {name:'Components',value:components.length}, {name:'Connectors',value:chats.length + integrations.length},
        {name:'Rules',value:rules.length}, {name:'Traits',value:traits.length},
      ];
      products.push({id,kind:'product',keepMounted:true,title:p.name,subtitle:'Product catalog',value:String(p.nodes.length),
        unit:p.nodes.length === 1 ? 'record' : 'records',detail:p.description,items:productItems,defaultSize:'wide',
        windowColumns:['Product','Value'],windowNote:p.description,
        windowRows:[...productItems,item('Connectors',chats.length+integrations.length),item('Traits',traits.length)],
        bars:bars.some(b => b.value) ? bars : [],
        open:() => open(id,productId,''),openLabel:'Open product'});
    }
    // Lead with products and active conversations, then fill remaining
    // slots with authorized measurements. Never persist default tile data.
    const tiles = [...products.slice(0,3),...conversations.slice(0,2),...metrics,
      ...products.slice(3),...conversations.slice(2)];
    for (const tile of tiles.slice(0,6)) tile.pinned = true;
    return tiles;
  }
}

// A number belongs to one reviewed list on one room panel. Never resolve
// it a second time against a refreshed map. Changing panels, closing chat
// or losing the current list cancels the proposal, including a late read.
class RoomProviderMenu {
  // The same signed-in list drives the dashboard and Ask model. Labels
  // are for display only. Never split opaque IDs on slashes or colons.
  static choices(providers) {
    return (providers || []).flatMap(({name:provider,description,modelIds,thinkingLevels,maxToolCalls,allowToolSearch})=>{
      // Capabilities describe the reviewed provider. Never copy them into
      // a saved provider setting or the request itself.
      const row={provider,description};
      if (Number.isInteger(maxToolCalls) && maxToolCalls>=1 && maxToolCalls<=4) row.maxToolCalls=maxToolCalls;
      if (allowToolSearch===true && row.maxToolCalls>=2) row.allowToolSearch=true;
      if (thinkingLevels===undefined) {
        if (modelIds===undefined) return [row];
        return Array.isArray(modelIds) ? modelIds.map(modelId=>({...row,modelId})) : [];
      }
      // Reject the entire declaration if a model lacks a complete,
      // ordered offer. No implicit downgrade to an unrestricted worker.
      if (!Array.isArray(modelIds) || new Set(modelIds).size!==modelIds.length ||
          !thinkingLevels || typeof thinkingLevels!=='object' || Array.isArray(thinkingLevels) ||
          Object.keys(thinkingLevels).length!==modelIds.length) return [];
      const rows=[];
      for (const modelId of modelIds) {
        const levels=thinkingLevels[modelId];
        if (!Object.hasOwn(thinkingLevels,modelId) || !Array.isArray(levels) || !levels.length) return [];
        let mask=0, prior=-1;
        for (const level of levels) {
          const index=globalThis.VroomSession.levels.indexOf(level);
          if (index<=prior) return [];
          mask|=1<<index;
          prior=index;
        }
        rows.push({...row,modelId,levels,mask});
      }
      return rows;
    });
  }
  static label({provider,modelId}) {
    return modelId===undefined ? provider : provider+' / '+modelId;
  }
  static thinking({thinkingLevel,runThinkingLevel}) {
    return thinkingLevel===undefined ? '' : 'Thinking · requested '+thinkingLevel+' · effective '+runThinkingLevel;
  }
  static detail(choice) {
    return [this.label(choice),this.thinking(choice)].filter(Boolean).join(' · ');
  }
  static same(a,b) {
    return a.provider===b.provider && a.modelId===b.modelId &&
      a.thinkingLevel===b.thinkingLevel && a.runThinkingLevel===b.runThinkingLevel;
  }
  // V resolves the requested level against this exact model's offer.
  static resolve({provider,modelId,mask},thinkingLevel) {
    const pair=modelId===undefined ? {provider} : {provider,modelId};
    if (!mask) return thinkingLevel===undefined ? pair : null;
    const {levels,thinking}=globalThis.VroomSession;
    const rank=thinking(levels.indexOf(thinkingLevel)+1,mask);
    return rank ? {...pair,thinkingLevel,runThinkingLevel:levels[rank-1]} : null;
  }
  static approved(row,target) {
    if (row.provider!==target.provider || row.modelId!==target.modelId) return false;
    const current=this.resolve(row,target.thinkingLevel);
    return !!current && this.same(current,target);
  }
  // Per-room reads carry the current actor's reviewed cache settings.
  // Do not reuse a previous catalog or put these fields into a prompt.
  static cache(room,{provider,modelId}) {
    const policy=room.promptCaches?.[provider], value=policy?.models?.[modelId];
    if (!Number.isSafeInteger(value?.ttlMs) || value.ttlMs<=0 ||
        !['short','long'].includes(policy.retention)) return '';
    return 'Prompt cache · '+policy.retention+' · '+value.ttlMs/1000+' s'+
      (value.refreshAfterMs ? ' · Warming allowed' : '');
  }
  static saved({defaultProvider,defaultModelId,defaultThinkingLevel,defaultRunThinkingLevel}) {
    const setting={provider:defaultProvider,modelId:defaultModelId,
      thinkingLevel:defaultThinkingLevel,runThinkingLevel:defaultRunThinkingLevel};
    return Object.values(setting).some(v=>v!==undefined) ? setting : null;
  }

  constructor(live) { this.live=live }
  compact(text) { return compactRequest(text) }
  cancel() {
    this.read?.abort();
    this.read=null;
    this.menu=null;
    this.pendingTools=null;
  }
  async tools(view,words) {
    const scope=view.tile?.models;
    const prior=this.pendingTools?.scope===scope ? this.pendingTools : null;
    this.cancel();
    if (!scope?.tools || !this.live() || busy) return view.say('Select a Vroom with model and context access.');
    const verb=words.length===1 ? 1 : ['', '', 'find', 'clear', 'confirm', 'cancel'].indexOf(words[1].toLowerCase());
    const query=words.slice(2).join(' ');
    const action=globalThis.VroomSession.tools(verb,new TextEncoder().encode(query).length,prior?.action || 0);
    const help='Type /tools find and a search term, or /tools clear.';
    if (!action) return view.say(help);
    if (action===5) return view.say('Tool selection canceled.');
    if (action===4) return this.saveTools(view,prior);
    const reading=this.read=new AbortController();
    const current=()=>this.live() && this.read===reading && view.tile?.models===scope;
    try {
      const result=await request('vroom.read',{id:scope.id,toolSetting:true},scope.product,reading.signal);
      if (!current()) return;
      const names=RoomProviderMenu.toolNames(result,scope);
      const title=view.tile.subtitle+' · '+view.tile.title+' · Revision '+scope.revision;
      const list=names.length ? 'Your tools · '+names.join(', ') : 'No tools selected.';
      if (action===1 || (action===3 && !names.length)) return view.say(title+'\n'+list+'\n'+help);
      this.pendingTools={scope,action,query};
      const proposal=action===2 ? 'Find and select up to eight tools for “'+query+'”?' : 'Clear your tools? '+list;
      view.say(title+'\n'+proposal+'\nType tools confirm or tools cancel. Only your selection changes.');
    } catch {
      if (current()) view.say('Tool list unavailable. Refresh the Vroom and try again.');
    } finally { if (this.read===reading) this.read=null }
  }
  static toolNames(result,scope) {
    if (result.id!==scope.id || result.revision!==scope.revision || !Number.isSafeInteger(result.revision) ||
        result.revision<1 || !Array.isArray(result.tools) || result.tools.length>32 ||
        result.tools.some(t=>!t || typeof t.name!=='string' || !t.name)) throw Error();
    return result.tools.map(t=>t.name);
  }
  static searchOffer(result,scope) {
    const saved=this.toolNames(result,scope), reads=result.catalogReads;
    const {names,digest,withSaved}=result.toolSearch || {};
    const validDigest=value=>typeof value==='string' && /^sha256:[0-9a-f]{64}$/.test(value);
    if (!Array.isArray(names) || !names.length || names.length>31 || new Set(names).size!==names.length ||
        names.some(n=>typeof n!=='string' || n==='tool_search' || !/^[a-z][a-z0-9_-]{0,63}$/.test(n)) ||
        !validDigest(digest)) throw Error();
    // A combined offer must cover exactly the saved, readable catalog aliases
    // in branch order. Keep ordinary search available if this review fails.
    if (Array.isArray(withSaved?.names) && withSaved.names.length && validDigest(withSaved.digest) &&
        withSaved.digest!==digest && Array.isArray(reads) && reads.length<=saved.length &&
        new Set(saved).size===saved.length && new Set(reads).size===reads.length &&
        reads.every(name=>saved.includes(name))) {
      const eligible=saved.filter(name=>reads.includes(name) && names.includes(name));
      if (eligible.length===withSaved.names.length && eligible.every((name,i)=>name===withSaved.names[i]))
        return {names,digest,withSaved:{names:eligible,digest:withSaved.digest}};
    }
    return {names,digest};
  }
  async saveTools(view,{scope,action,query}) {
    const args={id:scope.id,requestId:crypto.randomUUID(),revision:scope.revision,
      ...(action===2 ? {action:'tool_search',query} : {action:'clear_tools'})};
    let message='Change unconfirmed. Type /tools to check your selection.';
    lock(true);
    try {
      const ack=await request('vroom.write',args,scope.product);
      if (ack.id===args.id && ack.product===scope.product && ack.action===args.action &&
          ack.requestId===args.requestId && ack.revision===args.revision+1) {
        const names=ack.result?.details?.loaded;
        if (action===3) message='Your tool selection is clear.';
        else if (Array.isArray(names)) message=names.length ?
          'Selected · '+names.join(', ')+'\nIn Ask model, choose Include selected tools for this prompt.' :
          'No additional tools matched. Type /tools to see your selection.';
      }
    } catch {
      // A lost reply may follow a successful commit. Never repeat a write.
    } finally { lock(false) }
    await refresh({},true);
    const next=view.tile?.models;
    if (!this.live() || !next?.tools || next.id!==scope.id || next.product!==scope.product || next.user!==scope.user) return;
    view.toggleChat(true);
    view.say(message);
    view.input.focus();
  }
  async handle(view,parts,query=null) {
    if (this.pendingTools || (this.read && !this.menu)) this.cancel();
    const scope=view.tile?.models;
    if (!scope || !this.live() || busy) {
      this.cancel();
      return view.say('Select a Vroom panel with model access first.');
    }
    if (query!==null) {
      if (!query || [...query].length>500) {
        this.cancel();
        return view.say('Type /model find followed by up to 500 characters.');
      }
      return this.list(view,scope,query);
    }
    const arg=parts[1];
    const number=/^[1-9][0-9]{0,8}$/.test(arg) ? Number(arg) : 0;
    const verb=parts.length===1 ? 1 : number && parts.length<=3 ? 2 : parts.length!==2 ? 0 :
      arg==='clear' ? 3 : arg==='confirm' ? 4 : arg==='cancel' ? 5 : 0;
    const menu=this.menu?.scope===scope ? this.menu : null;
    const action=globalThis.VroomSession.command(verb,number,menu?.choices.length ?? scope.choices.length,menu?.pending ?? -2);
    switch (action) {
      case 1: return this.list(view,scope);
      case 2: case 3: {
        menu.pending=action===2 ? number : 0;
        const row=menu.pending ? menu.choices[menu.pending-1] : null;
        const asked=parts[2] ?? (row?.levels ? menu.requested : undefined);
        menu.proposal=row ? RoomProviderMenu.resolve(row,asked) : {provider:''};
        if (!menu.proposal) {
          this.cancel();
          return view.say('Thinking level unavailable. Type model to check the options.');
        }
        if (row?.levels) menu.requested=asked;
        const choice=row ? 'Set '+RoomProviderMenu.label(row)+' as the default' : 'Clear the default provider';
        const note=RoomProviderMenu.thinking(menu.proposal);
        return view.say(choice+' for '+menu.title+'? '+(note ? note+'. ' : '')+
          'This affects new prompts for everyone in this Vroom. Type model confirm or model cancel.');
      }
      case 4: return this.save(view,menu);
      case 5: this.cancel();return view.say('Provider selection canceled.');
      default:
        this.cancel();
        return view.say('Type model to list providers, then model and a listed number, or model clear.');
    }
  }
  static matches(scope,hits) {
    if (!Array.isArray(hits) || hits.length>scope.choices.length) throw Error();
    const id=p=>JSON.stringify([p.provider,p.modelId]);
    const declared=new Map(scope.choices.map(p=>[id(p),p]));
    if (declared.size!==scope.choices.length) throw Error();
    return hits.map(hit=>{
      if (typeof hit?.provider!=='string' ||
          (hit.modelId!==undefined && typeof hit.modelId!=='string') ||
          Object.keys(hit).some(k=>k!=='provider' && k!=='modelId')) throw Error();
      const key=id(hit),choice=declared.get(key);
      if (!choice) throw Error();
      declared.delete(key);
      return choice;
    });
  }
  async list(view,scope,query=null) {
    this.cancel();
    const reading=this.read=new AbortController();
    const current=()=>this.live() && this.read===reading && view.tile?.models===scope;
    try {
      const args={id:scope.id,providerSetting:true};
      if (query!==null) args.query=query;
      const result=await request('vroom.read',args,scope.product,reading.signal);
      if (!current()) return;
      const stored=RoomProviderMenu.saved(result);
      const setting=stored ?? result.suggestedModel;
      if (result.id!==scope.id || result.product!==scope.product || result.archived!==false ||
          result.revision!==scope.revision || !Number.isSafeInteger(result.revision) || result.revision<1 ||
          (setting && (result.providerUnavailable || !scope.choices.some(p=>RoomProviderMenu.approved(p,setting))))) throw Error();
      const title=view.tile.subtitle+' · '+view.tile.title+' · Revision '+result.revision;
      const choices=query===null ? scope.choices : RoomProviderMenu.matches(scope,result.modelMatches);
      if (!choices.length) return view.say('No matching models. Type /model to see all approved choices.');
      // Bind subsequent numbers to exactly the list shown for this revision.
      this.menu={scope,choices,title,pending:-1,requested:setting?.thinkingLevel ?? 'medium'};
      const saved=result.providerUnavailable ? 'Unavailable' : stored ? RoomProviderMenu.detail(stored) :
        setting ? 'None · '+(result.suggestionSource==='policy' ? 'Product default' : 'Suggested')+
          ' · '+RoomProviderMenu.detail(setting) : 'None';
      const rows=choices.map((p,i)=>[(i+1)+'. '+RoomProviderMenu.label(p),
        p.levels ? 'Supports '+p.levels.join(', ') : '',RoomProviderMenu.cache(result,p)].filter(Boolean).join(' · '));
      const example=choices.findIndex(p=>p.levels)+1;
      const hint=example ? ' Append a thinking level, e.g. model '+example+' medium.' : '';
      view.say(title+'\nDefault provider · '+saved+'\n'+rows.join('\n')+
        '\nType model and a number to choose, or model clear.'+hint+
        ' Search with /model find followed by a name or ID.');
    } catch {
      if (!current()) return;
      this.cancel();
      await refresh({},true);
      if (this.live() && view.tile?.models?.id===scope.id && view.tile.models.product===scope.product) {
        view.toggleChat(true);
        view.say('Provider list unavailable or changed. Type model to check again.');
      }
    } finally { if (this.read===reading) this.read=null }
  }
  async save(view,{scope,proposal}) {
    this.cancel();
    // CAS binds the reviewed revision. The broker repeats the current
    // grant and registry checks immediately before the durable commit.
    const args={action:'set_provider',id:scope.id,...proposal,
      requestId:crypto.randomUUID(),revision:scope.revision};
    let confirmed=false;
    lock(true);
    try {
      const ack=await request('vroom.write',args,scope.product);
      confirmed=ack.id===args.id && ack.product===scope.product && ack.action===args.action &&
        ack.requestId===args.requestId && ack.revision===args.revision+1;
    } catch {
      // A transport error can hide a successful commit. Never auto-replay
      // a shared change or assume the selected alias is still available.
    } finally { lock(false) }
    await refresh({},true);
    const next=view.tile?.models;
    if (!this.live() || !next || next.id!==scope.id || next.product!==scope.product || next.user!==scope.user) return;
    view.toggleChat(true);
    view.say(!confirmed ? 'Change unconfirmed. Type model to check the current default.' :
      args.provider ? 'Default provider saved for new prompts.' : 'Default provider cleared.');
    view.input.focus();
  }
}
