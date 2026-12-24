'use strict';
const reports = JSON.parse(document.querySelector('#reports').textContent);
let run = location.hash==='#ready' ? 1 : 0;
const title=s=>s[0].toUpperCase()+s.slice(1);
const api=s=>({openapi:'OpenAPI',graphql:'GraphQL',grpc:'gRPC',rest:'REST',websocket:'WebSocket',asyncapi:'AsyncAPI',event:'Event',soap:'SOAP'})[s]||s;
function board(id='') {
  location.assign('/#'+(run?'ready':'initial')+(id?'/'+encodeURIComponent(id):''));
}
function tiles(index) {
  const {services,summary}=reports[index].delivery;
  const stage=(s,name)=>s.stages.find(e=>e.id===name).result;
  const counts=fn=>Object.entries(services.reduce((m,s)=>{
    const key=fn(s);m[key]=(m[key]||0)+1;return m;
  },Object.create(null))).map(([name,value])=>({name,value}));
  const byApi=counts(s=>api(stage(s,'api').type));
  const byGateway=counts(s=>stage(s,'gateway').family);
  const byService=fn=>services.map(s=>({name:title(s.id),value:fn(s)}));
  const passed=k=>services.filter(s=>stage(s,k).ready).length;
  const checks=k=>byService(s=>stage(s,k).ready?'Pass':'Blocked');
  // Show blocked services first, retaining the source order within a group.
  const statusRows=(ready,note,positive='Pass')=>services.map(s=>({
    name:title(s.id),note:note(s),value:ready(s)?positive:'Blocked',tone:ready(s)?'good':'warn'
  })).sort((a,b)=>Number(a.tone==='good')-Number(b.tone==='good'));
  const blocked=services.filter(s=>!s.ready).map(s=>title(s.id));
  const common={pinned:true,openLabel:'Open service matrix',open:()=>board()};
  const metrics=[
    {...common,id:'product:system-inventory',kind:'product',subtitle:'Product 01',title:'System Inventory',
      value:summary.services,unit:'services',detail:summary.operations+' operations across '+byApi.length+' API types.',
      windowColumns:['Service','API · Stack','Ops'],
      windowRows:services.map(s=>({name:title(s.id),note:api(stage(s,'api').type)+' · '+s.stack,value:stage(s,'api').operations.length})),
      items:byService(s=>api(stage(s,'api').type)+' · '+s.stack),bars:byService(s=>stage(s,'api').operations.length)},
    {...common,id:'product:delivery-pipeline',kind:'product',subtitle:'Product 02',title:'Delivery Pipeline',
      value:summary.ready+' / '+summary.services,unit:'ready',tone:blocked.length?'warn':'good',
      detail:blocked.length?'Blocked by checks on '+blocked.join(', ')+'.':'All services passed their declared checks.',
      windowColumns:['Service','Blocked at','Status'],
      windowRows:statusRows(s=>s.ready,s=>[...new Set(s.issues.map(i=>title(i.stage)))].join(', ')||'—','Ready'),
      items:byService(s=>s.ready?'Ready':'Blocked'),bars:byService(s=>s.ready?1:0)},
    {...common,id:'metric:apis',kind:'apis',title:'APIs',subtitle:'Inventory',value:byApi.length,unit:'types',
      windowColumns:['API','Services'],
      detail:'Service counts grouped by API type.',items:byApi,bars:byApi},
    {...common,id:'metric:gateways',kind:'gateways',title:'Gateways',subtitle:'Inventory',value:byGateway.length,unit:'groups',
      windowColumns:['Family','Services'],
      detail:'Services grouped by gateway family, including direct connections.',items:byGateway,bars:byGateway},
    {...common,id:'metric:security',kind:'security',title:'Security',subtitle:'Delivery',value:passed('security'),unit:'passing',
      detail:'Security checks cover credentials, transport, critical findings and gateways.',
      windowColumns:['Service','Critical','Status'],
      windowRows:statusRows(s=>stage(s,'security').ready,s=>stage(s,'security').critical),
      items:checks('security'),bars:byService(s=>stage(s,'security').ready?1:0)},
    {...common,id:'metric:quality',kind:'quality',title:'Quality',subtitle:'Delivery',value:passed('quality'),unit:'passing',
      detail:'Test coverage by service. Gates include tests and latency.',
      windowColumns:['Service','Coverage','Status'],
      windowRows:statusRows(s=>stage(s,'quality').ready,s=>stage(s,'quality').coverage+'%'),
      items:byService(s=>stage(s,'quality').coverage+'% coverage · '+(stage(s,'quality').ready?'Pass':'Blocked')),
      bars:byService(s=>stage(s,'quality').coverage)}
  ];
  const extra=services.map(s=>({
    id:'service:'+s.id,kind:'service',title:title(s.id),subtitle:api(stage(s,'api').type)+' · '+s.stack,
    value:s.ready?'Ready':'Blocked',tone:s.ready?'good':'warn',
    windowColumns:['Property','Value'],
    windowNote:s.issues.map(i=>i.action).join(' '),
    windowRows:[{name:'API',value:api(stage(s,'api').type)},{name:'Stack',value:s.stack},
      {name:'Gateway',value:stage(s,'gateway').type},{name:'Storage',value:stage(s,'backend').store},
      {name:'Critical findings',value:stage(s,'security').critical},{name:'Coverage',value:stage(s,'quality').coverage+'%'},
      {name:'Tests',value:stage(s,'quality').tests},{name:'Latency',value:stage(s,'quality').latencyMs+' ms'}],
    detail:s.issues.map(i=>i.action).join(' ')||'All six stages passed the declared checks.',
    items:[{name:'Gateway',value:stage(s,'gateway').type},{name:'Storage',value:stage(s,'backend').store},
      {name:'Coverage',value:stage(s,'quality').coverage+'%'},{name:'Latency',value:stage(s,'quality').latencyMs+' ms'}],
    openLabel:'Inspect '+title(s.id),open:()=>board(s.id)
  }));
  return [...metrics,...extra];
}
async function preferences(value) {
  const response=await fetch('/api/dashboard',value?{
    method:'PUT',headers:{'content-type':'application/json'},body:JSON.stringify(value)
  }:{cache:'no-store'});
  if (!response.ok) throw Error('Dashboard preferences unavailable');
  return response.json();
}
const dashboard=new window.VroomDashboard(document.querySelector('main'),{
  title:'Product dashboard',subtitle:'Private demo  /  Sample services',
  onTheme:name=>{document.body.dataset.theme=name},
  onMobileExit:()=>board(),onRun:i=>buttons[i].click(),
  tiles:tiles(run),read:()=>preferences(),save:preferences,onClose:()=>board(),closeLabel:'Back to service matrix'
});
const buttons=[...document.querySelectorAll('nav button')];
function selectRun(i) {
  if (run!==i) {run=i;dashboard.update(tiles(i))}
  buttons.forEach((b,j)=>b.setAttribute('aria-pressed',String(j===i)));
  document.querySelector('.run-name').textContent=buttons[i].textContent;
  document.querySelector('a').href=run?'/#ready':'/#initial';
}
buttons.forEach((b,i)=>b.onclick=()=>{
  history.replaceState(null,'',i?'#ready':'#initial');selectRun(i);
});
selectRun(run);
