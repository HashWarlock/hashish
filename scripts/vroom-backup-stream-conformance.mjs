// Pinned worker chunking, target streaming and session ownership. No
// live store, vendor accounts, credentials or network requests.
import assert from 'node:assert/strict';
import {source,part,load,fixture} from './vroom-provider-fixtures.mjs';

const src=name=>source('apps/roam/plugins/backup/'+name);
const error=(reason,msg)=>Object.assign(new Error(msg),{kind:'invalid',reason});
const own=src('own');
const {CHUNK_BYTES,copyName}=load(part(own,'export const CHUNK_BYTES','/** What creating')+
  part(own,'export function copyName','// Why an upload'),'{CHUNK_BYTES,copyName}');
assert.equal(CHUNK_BYTES,1048576);
const ChunkedRemote=load(part(src('chunked-remote'),'export class ChunkedRemote'),'ChunkedRemote',{CHUNK_BYTES,invalid:error});
const StreamedUpload=load(part(src('streamed-upload'),'const UPLOAD_IDLE_MS'),'StreamedUpload');
const cases=[];
const it=(name,fn)=>cases.push({name,fn});
const env={assert,it,test:it,describe:(_,fn)=>fn(),ChunkedRemote,CHUNK_BYTES,StreamedUpload,
  ids:{session:s=>s},context:{},isChordError:(e,k)=>e?.kind===k};
load(part(src('test/chunked-remote.test'),'type Asked ='),'true',env);
load(part(src('test/streamed-upload.test'),'function reader('),'true',env);
assert.equal(cases.length,5);
for(const {fn} of cases)await fn();

// Run the source server handlers. The synthetic target reports slot
// ownership and reads each accepted chunk before the next can arrive.
let serial=0;
let server,dispose;
const store={enabled:{value:true},target:{value:{target:'one'}},track:async()=>{}};
const gone=new Set();
const out=[],ended=[],metadata=[],listeners=[];
const storeKey={},thingsKey={};
const targets=new Map();
let openings=0,closed=0;
const target={
  device:'fixture',
  close:async()=>{closed++;},
  remote:{
    async putBatch(name,after,to,device,body,ctx,opts){
      const entries=targets.get(name)??[];
      const taken=entries.find(x=>x.after===after);
      if(taken)return {type:'exists',to:taken.to,device};
      const head=entries.at(-1)?.to??0;
      if(after!==head)return {type:'not_head',head};
      const sizes=[],data=[];
      try{
        for await(const bytes of body){
          sizes.push(bytes.length);
          if(bytes.length<15)data.push(...bytes);
        }
      }catch(e){ended.push(name);throw e;}
      const row={name,after,to,device,sizes,data,archive:opts.archive??false};
      targets.set(name,[...entries,row]);
      out.push(row);
      return {type:'created'};
    },
    async putMeta(name,meta){metadata.push({name,...meta});}
  }
};
const serve=load(part(src('uploads'),'export function serveUploads'),'serveUploads',{
  StreamedUpload,copyName,Uploads:{},BackupStore:storeKey,Things:thingsKey,BackupTargets:{},BackupKind:{name:'backup'},
  effectsOpen:()=>({value:true}),openChoice:async(_,choice)=>{
    if(choice.target==='down')return {kind:'unreachable',message:'no'};
    if(choice.target==='invalid')return {kind:'invalid',message:'no'};
    openings++;return {kind:'ready',target};
  },
  uuidv7:()=>String(++serial),BACKGROUND_CONTEXT:{},PluginError:class extends Error{
    constructor(kind,text){super(text);this.kind=kind;}
  },messages:{message:s=>s},BACKUP_PAUSED:'paused',SESSION_GONE:'gone',
  NO_TARGET:'no_target',UNREACHABLE:'unreachable',INVALID_TARGET:'invalid_target',invalid:error
});
serve({serve(_,make){server=make({},{
  get:k=>k===storeKey?store:{archivedOf:async({workspaces})=>workspaces.filter(s=>!gone.has(s))},
  registry:()=>({value:{}}),on:(ref,fn)=>listeners.push(fn),
  open:(start,end)=>{const pending=start();dispose=async()=>end(await pending);}
});}});
const begin=(extra={})=>server.begin({session:'s1',after:0,to:3,...extra},{});
const append=(upload,bytes,session='s1')=>server.append({upload,session,bytes:Uint8Array.from(bytes)},{});
const finish=upload=>server.finish({upload,session:'s1'},{});
const abort=upload=>server.abort({upload,session:'s1'},{});
const changes=()=>{for(const fn of listeners)fn();};
const rows=[];
async function attempt(label,run){
  let result;
  try{
    const v=await run();
    result=typeof v==='string'?v:(v?.result?.type??v?.type??v?.kind??'ok');
  }catch(e){if(!e.kind)throw e;result=e.kind;}
  rows.push({label,result});
}
const slot=await begin();
await append(slot.upload,[1,2]);await append(slot.upload,[3]);
await attempt('create',()=>finish(slot.upload));
await attempt('exists',begin);
await attempt('gap',()=>begin({after:7,to:9}));
const prior=await begin({after:3,to:5});
await attempt('other',()=>append(prior.upload,[5],'s2'));
await append(prior.upload,[6]);
const replacement=await begin({after:3,to:5,archive:true});
await attempt('retired',()=>finish(prior.upload));
await abort(prior.upload);
await append(replacement.upload,[9]);
await attempt('archive',()=>finish(replacement.upload));
const copied=await begin({copy:'7f3a2c1e'});
await append(copied.upload,[8]);
await attempt('copy',()=>finish(copied.upload));
await server.describe({name:'s1',copy:'7f3a2c1e',at:'2026-12-01T16:40:00.000Z'},{});
const next=()=>begin({after:5,to:9});
const stopped=await next();await append(stopped.upload,[10]);
await abort(stopped.upload);await server.drain({session:'s1'});
await attempt('aborted',()=>finish(stopped.upload));
const lock=await next();await append(lock.upload,[11]);
store.enabled.value=false;changes();
await attempt('locked',next);
await server.drain({session:'s1'});
store.enabled.value=true;changes();
const switched=await next();await append(switched.upload,[12]);
store.target.value={target:'two'};changes();
await server.drain({session:'s1'});
await attempt('switched',()=>finish(switched.upload));
for(const choice of [null,'down','invalid']){
  store.target.value=choice?{target:choice}:null;
  await attempt(choice??'none',next);
}
store.target.value={target:'one'};
gone.add('s1');await attempt('deleted',next);gone.delete('s1');
const [a,b]=await Promise.all([next(),next()]);
await attempt('concurrent',()=>append(a.upload,[1]));
await append(b.upload,[13]);
const done=finish(b.upload),repeat=next();
await attempt('committed',()=>done);
await attempt('after_finish',()=>repeat);
const chunks=[];
const upload=new ChunkedRemote('s2',(fn,ctx)=>fn({
  begin:args=>server.begin({...args,session:'s2'},ctx),
  append:({bytes,upload})=>{chunks.push(bytes.length);return append(upload,bytes,'s2');},
  finish:args=>server.finish({...args,session:'s2'},ctx),
  abort:args=>server.abort({...args,session:'s2'},ctx)
},ctx));
async function* pieces(){
  const size=2*CHUNK_BYTES+5,part=Math.floor(CHUNK_BYTES/3);
  for(let i=0;i<size;i+=part)yield new Uint8Array(Math.min(part,size-i)).fill(37);
}
await attempt('chunked',()=>upload.putBatch('s2',0,6,'unused',pieces(),{}));
await attempt('foreign',()=>upload.putBatch('s1',0,6,'unused',pieces(),{}));
await server.drain({session:'s2'});
await dispose();
assert.deepEqual(chunks,[CHUNK_BYTES,CHUNK_BYTES,5]);
assert.equal(openings,closed);
assert.equal(out.length,5);
assert.equal(rows.length,19);
fixture('internal/roombackup/testdata/pi-backup-stream.json',{cases:cases.map(c=>c.name),rows,out,metadata,aborted:ended.length});
console.log(cases.length,'original tests,',rows.length,'server outcomes,',out.length,'published,',ended.length,'aborted,',closed,'targets closed');
