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
    const tiles = this.tiles(open);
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
        if (live() && error.message !== 'Dashboard revision conflict') await refresh({},true);
        throw error;
      }
      if (!live()) throw Error('Dashboard closed');
      return result;
    };
    this.view = new window.VroomDashboard(host,{
      title:'Product dashboard', subtitle:'Vroom', closeLabel:'Back to map', tiles,
      models:new RoomProviderMenu(live),
      onClose:() => { if (live()) $('#canvas').click() },
      read:() => preferences('dashboard.read',{}),
      save:({revision,theme,tiles}) => {
        if (!live() || tiles.some(t => !this.ids.has(t.id))) throw Error('Dashboard selection changed');
        return preferences('dashboard.save',{revision,theme,tiles:tiles.map(({id,size,pane}) =>
          pane === undefined ? {id,size} : {id,size,pane})});
      },
    });
  }

  tiles(open) {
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
          const models = choices.length ? {product:productId,id:room.id,revision:room.revision,user:p.user,choices} : null;
          conversations.push({id,kind:'room',title:room.title,subtitle:p.name,value:String(room.messageCount),models,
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
      products.push({id,kind:'product',title:p.name,subtitle:'Product catalog',value:String(p.nodes.length),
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
    return (providers || []).flatMap(({name:provider,description,modelIds})=>{
      if (modelIds===undefined) return [{provider,description}];
      if (!Array.isArray(modelIds)) return [];
      return modelIds.map(modelId=>({provider,modelId,description}));
    });
  }
  static label({provider,modelId}) {
    return modelId===undefined ? provider : provider+' / '+modelId;
  }
  static same(a,b) {
    return a.provider===b.provider && a.modelId===b.modelId;
  }
  static fields({provider,modelId}) {
    return modelId===undefined ? {provider} : {provider,modelId};
  }
  static saved({defaultProvider,defaultModelId}) {
    return {provider:defaultProvider,modelId:defaultModelId};
  }

  constructor(live) { this.live=live }
  cancel() {
    this.read?.abort();
    this.read=null;
    this.menu=null;
  }
  async handle(view,parts) {
    const scope=view.tile?.models;
    if (!scope || !this.live() || busy) {
      this.cancel();
      return view.say('Select a Vroom panel with model access first.');
    }
    const arg=parts[1];
    const number=/^[1-9][0-9]{0,8}$/.test(arg) ? Number(arg) : 0;
    const verb=parts.length===1 ? 1 : parts.length!==2 ? 0 :
      number ? 2 : arg==='clear' ? 3 : arg==='confirm' ? 4 : arg==='cancel' ? 5 : 0;
    const menu=this.menu?.scope===scope ? this.menu : null;
    const action=globalThis.VroomSession.command(verb,number,scope.choices.length,menu?.pending ?? -2);
    switch (action) {
      case 1: return this.list(view,scope);
      case 2: case 3: {
        menu.pending=action===2 ? number : 0;
        const choice=menu.pending ? 'Set '+RoomProviderMenu.label(scope.choices[number-1])+' as the default' : 'Clear the default provider';
        return view.say(choice+' for '+menu.title+'? This affects new prompts for everyone in this Vroom. Type model confirm or model cancel.');
      }
      case 4: return this.save(view,menu);
      case 5: this.cancel();return view.say('Provider selection canceled.');
      default:
        this.cancel();
        return view.say('Type model to list providers, then model and a listed number, or model clear.');
    }
  }
  async list(view,scope) {
    this.cancel();
    const reading=this.read=new AbortController();
    const current=()=>this.live() && this.read===reading && view.tile?.models===scope;
    try {
      const result=await request('vroom.read',{id:scope.id,providerSetting:true},scope.product,reading.signal);
      if (!current()) return;
      const setting=RoomProviderMenu.saved(result);
      if (result.id!==scope.id || result.product!==scope.product || result.archived!==false ||
          result.revision!==scope.revision || !Number.isSafeInteger(result.revision) || result.revision<1 ||
          ((setting.provider!==undefined || setting.modelId!==undefined) &&
            !scope.choices.some(p=>RoomProviderMenu.same(p,setting)))) throw Error();
      const title=view.tile.subtitle+' · '+view.tile.title+' · Revision '+result.revision;
      this.menu={scope,title,pending:-1};
      const saved=result.providerUnavailable ? 'Unavailable' : RoomProviderMenu.label(setting) || 'None';
      const rows=scope.choices.map((p,i)=>(i+1)+'. '+RoomProviderMenu.label(p));
      view.say(title+'\nDefault provider · '+saved+'\n'+rows.join('\n')+
        '\nType model and a number to choose, or model clear.');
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
  async save(view,{scope,pending}) {
    this.cancel();
    // CAS binds the reviewed revision. The broker repeats the current
    // grant and registry checks immediately before the durable commit.
    const choice=pending ? RoomProviderMenu.fields(scope.choices[pending-1]) : {provider:''};
    const args={action:'set_provider',id:scope.id,...choice,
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
