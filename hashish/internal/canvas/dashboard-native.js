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
        for (const room of rooms) {
          const id = 'room:' + productId + ':' + room.id;
          conversations.push({id,kind:'room',title:room.title,subtitle:p.name,value:String(room.messageCount),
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
