// The packaged page contains synthetic snapshots produced by V.
// Only layout and review markers are mutable. Never accept a snapshot from a client.
export function createBoard(page,services) {
const headers = {
  'cache-control':'private, no-store',
  'x-content-type-options':'nosniff',
  'referrer-policy':'no-referrer',
  'content-security-policy':"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
};
const json = (value,status=200) => new Response(JSON.stringify(value),{status,headers:{...headers,'content-type':'application/json; charset=utf-8'}});
function allowedSet(input,ids) {
  return Array.isArray(input) && input.length<=ids.length && new Set(input).size===input.length && input.every(id=>ids.includes(id));
}
async function read(db,key,ids) {
  const row=await db.prepare('SELECT revision, ordering, reviewed FROM board_state WHERE run=?').bind(key).first();
  return row ? {revision:row.revision,order:JSON.parse(row.ordering),reviewed:JSON.parse(row.reviewed)}
    : {revision:0,order:ids,reviewed:[]};
}
async function handle(request,env) {
  if (!request.headers.get('oai-authenticated-user-id')) return json({error:'Sign in to access the private board'},401);
  const url=new URL(request.url);
  if(url.pathname==='/' && request.method==='GET'){
    return new Response(page,{headers:{...headers,'content-type':'text/html; charset=utf-8'}})
  }
  const key=url.pathname.match(/^\/api\/board\/([0-9a-f]{64})$/)?.[1];
  if(!key || !Object.hasOwn(services,key))return json({error:'Unknown run'},404);
  const ids=services[key];
  if(request.method==='GET') return json(await read(env.DB,key,ids));
  if(request.method!=='PUT')return json({error:'Method not allowed'},405);
  if(request.headers.get('origin')!==url.origin || request.headers.get('content-type')!=='application/json')return json({error:'Expected this board as origin'},403);
  const size=Number(request.headers.get('content-length'));
  if(!Number.isSafeInteger(size)||size<1||size>4096)return json({error:'Invalid body length'},413);
  const body=await request.json().catch(()=>null);
  if(!body || Object.keys(body).sort().join(',')!=='order,reviewed,revision'||!Number.isSafeInteger(body.revision)||
     body.revision<0||body.revision>=2147483647||!allowedSet(body.order,ids)||
     body.order.length!==ids.length||!allowedSet(body.reviewed,ids))return json({error:'Invalid board state'},400);
  const order=JSON.stringify(body.order), reviewed=JSON.stringify(body.reviewed);
  const stmt=body.revision===0 ?
    env.DB.prepare('INSERT INTO board_state(run,revision,ordering,reviewed) VALUES(?,1,?,?) ON CONFLICT(run) DO NOTHING').bind(key,order,reviewed) :
    env.DB.prepare('UPDATE board_state SET revision=revision+1, ordering=?, reviewed=? WHERE run=? AND revision=?').bind(order,reviewed,key,body.revision);
  const result=await stmt.run();
  return json(await read(env.DB,key,ids),result.meta.changes===1?200:409)
}
return {async fetch(request,env){
  try{return await handle(request,env)}catch{return json({error:'Unable to reach the shared board'},503)}
}};
}
