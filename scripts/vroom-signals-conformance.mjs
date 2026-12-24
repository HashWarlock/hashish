// Node 24. Execute the unmodified signal module, its schema compiler and
// Chord JSON validator from the pinned Git objects. No host, timer or I/O
// adapters take part in the decisions.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { performance } from 'node:perf_hooks';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-signals-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':packages/';
for (const name of ['durable','chord'])
  assert.equal(git('rev-parse','--verify',root+name).trim(),projects['packages/'+name].tree);
const schemaTree=git('rev-parse','--verify',root+'schema/src').trim();
const sources=new Map();
for (const file of ['durable/src/signals','chord/src/json',
  ...['index','builders','validator','checks','resolver','shared','annotations','coerce','compiler','explain']
    .map(name=>'schema/src/'+name)]) {
  sources.set('pin:/'+file+'.ts',git('cat-file','blob',root+file+'.ts'));
}
const aliases=new Map([
  ['@earendil-works/pi-schema','pin:/schema/src/index.ts'],
  ['@earendil-works/chord/json','pin:/chord/src/json.ts'],
]);
const hooks=registerHooks({
  resolve(specifier,{parentURL}) {
    const url=aliases.get(specifier)??new URL(specifier,parentURL).href;
    assert.ok(sources.has(url),'Unexpected signal dependency '+url);
    return {url,shortCircuit:true};
  },
  load(url) {
    return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
  },
});
const [pi,{obj,str}]=await Promise.all([import('pin:/durable/src/signals.ts'),
  import('pin:/schema/src/index.ts')]).finally(()=>hooks.deregister());

const started=performance.now();
const definitions=[],deliveries=[],reads=[],sleeps=[],submissions=[];
const name='test.answer', key='a', schema=obj({text:str()});
const openSchema=obj({text:str()},{open:true});
const answer=pi.defineSignal({name,version:1,schema});
const open=pi.defineSignal({name:'test.open',version:1,schema:openSchema});
const a=answer.key(key), b=answer.key('b'), other=open.key(key), path=answer.key('部署/a');
const text={text:'Ready ✓'};
const item=(value,version=1)=>({version,value});
const memo=(k,v)=>({['pi.signal.'+k.signal+'/'+k.key]:v});
const expired={expired:true}, available=item({text:'Stored'}), consumed={...available,consumed:true};
const preserved={unrelated:{trace:[1,'two',false,null]}};
const sleeping=(signals,until)=>({status:'sleeping',...(signals && {signals}),...(until!==undefined && {until})});
const epoch=1_700_000_000_123, max=Number.MAX_SAFE_INTEGER;

for (const [signal,version,k] of [
  [name,1,key],[name,2,''],['',1,key],['/',1,key],['a/b',1,key],['a/',1,key],
  [name,-1,key],[name,0,key],[name,2,'a/b'],[' ',1,' '],['部署',7,'β/γ'],
  ['constructor',1,'__proto__'],['toString',1,'/'],['pi.signal.',1,'key'],
]) {
  let token,listed;
  try { token=pi.defineSignal({name:signal,version,schema}); listed=token.key(k); }
  catch (err) { assert.ok(err instanceof TypeError); }
  if (listed) assert.deepEqual(listed,{signal,key:k});
  definitions.push({name:signal,version,key:k,defined:!!token,listed:!!listed});
}

// Missing and closed tasks short-circuit validation. On live tasks an
// invalid value takes precedence over a duplicate or an expired key.
function deliver(state,{found=true,abort=false,token=answer,k=key,value=text,now=epoch,memos={},nonfinite}={}) {
  const record=found ? {state,memos,abortRequested:abort} : undefined;
  const before=structuredClone(record);
  const input=nonfinite ? {...value,extra:[Number(nonfinite)]} : value;
  const out=pi.deliverSignal(record,token,k,input,now);
  assert.deepEqual(record,before);
  if (out.record) assert.deepEqual({...out.record,memos},before);
  deliveries.push({state,found,abort,signal:token.name,key:k,value,...(nonfinite && {nonfinite}),now,memos,
    result:out.result,changed:!!out.record,expected:out.record?.memos??{}});
}
for (const status of ['pending','running','waiting','sleeping','completing','terminal']) {
  const state=status==='sleeping' ? sleeping([a],epoch) : {status};
  for (const abort of [false,true]) {
    deliver(state,{abort});
    deliver(state,{abort,value:{text:1},memos:memo(a,available)});
    deliver(state,{abort,k:''});
  }
}
const active={status:'running'};
deliver(active,{found:false});
deliver(active,{found:false,abort:true,k:'',value:null});
for (const value of [null,false,0,'string',[text],{},{text:0},{text:null},{...text,extra:true},{text:''}])
  deliver(active,{value});
for (const k of ['a/b','部署/a',' ','toString','__proto__']) deliver(active,{k,memos:preserved});
for (const nonfinite of ['NaN','Infinity','-Infinity']) deliver(active,{token:open,nonfinite});
deliver(active,{token:open,value:{...text,extra:[true,null,0.25,{n:-1}]}});
for (const stored of [available,consumed,expired]) {
  const memos={...preserved,...memo(a,stored)};
  for (const value of [text,{text:1}]) {
    deliver(active,{memos,value});
    deliver(sleeping([a],epoch),{memos,value});
  }
}
for (const now of [epoch-1,epoch,epoch+1]) {
  for (const signals of [[a],[b],[other],[other,b,a],[]]) {
    deliver(sleeping(signals,epoch),{now,memos:{...preserved,...memo(b,available)}});
  }
}
for (const [until,now] of [[undefined,epoch],[0,0],[1.25,1],[1.25,1.25],[max,max-1],[max,max]])
  deliver(sleeping([a],until),{now});
assert.deepEqual([...new Set(deliveries.map(r=>r.result))].sort(),
  ['closed','delivered','duplicate','invalid','not_found']);

// Read an earlier string through a versioned migration. Every read preserves
// the original memo, including one whose value has already served a wake.
// The open schema allows extra fields, so Infinity tests JSON admission.
for (const migration of ['none','upgrade','throws','wrong','nonfinite']) {
  const token=pi.defineSignal({name,version:3,schema:openSchema,...(migration==='none' ? {} : {
    migrate(value,from) {
      if (migration==='throws') throw Error('migration rejected');
      if (migration==='wrong') return {text:from};
      if (migration==='nonfinite') return {text:'old',other:Infinity};
      return {text:value+' v'+from};
    },
  })});
  for (const stored of [undefined,expired,item('old'),{...item('旧',2),consumed:true},item(text,3),
    {...item(text,3),consumed:true},item(text,4)]) {
    const memos={...memo(b,available),...(stored && memo(a,stored))};
    const before=structuredClone(memos);
    let state,failed=false;
    try { state=pi.readSignal(memos,token,key); }
    catch (err) { assert.match(err.message,/newer than|migration/); failed=true; }
    assert.deepEqual(memos,before);
    reads.push({migration,memos,failed,kind:state?.kind??'',...(state?.kind==='value' && {value:state.value})});
  }
}

// checkSleep admits a new wait. Evaluate due and wake separately even for a
// key which expired after admission. The reservation writes a delta only.
function sleep(state,now,memos={}) {
  const before=structuredClone({state,memos});
  let accepted=true;
  try { pi.checkSleep(state,memos,7); }
  catch (err) { assert.match(err.message,/cannot sleep/); accepted=false; }
  const due=pi.sleepDue(state,memos,now);
  const out=pi.sleepWake(state,memos,now);
  assert.equal(!!out,due);
  assert.deepEqual({state,memos},before);
  sleeps.push({state,now,memos,accepted,due,reason:out?.wake.reason??'',signal:out?.wake.signal??'',
    key:out?.wake.key??'',delta:out?.memos??{}});
}
for (const signals of [undefined,[],[a],[a,b],[a,a],[path]]) {
  sleep(sleeping(signals),epoch);
  for (const now of [epoch-1,epoch,epoch+1]) sleep(sleeping(signals,epoch),now);
}
for (const first of [undefined,available,consumed,expired]) {
  for (const second of [undefined,available,consumed,expired]) {
    const memos={...preserved,...(second && memo(b,second)),...(first && memo(a,first))};
    for (const signals of [[a,b],[b,a]]) {
      for (const now of [epoch-1,epoch]) sleep(sleeping(signals,epoch),now,memos);
    }
  }
}
for (const k of [other,path]) {
  sleep(sleeping([a,k],epoch),epoch,{...memo(a,consumed),...memo(k,available)});
  sleep(sleeping([k,a]),epoch,{...memo(a,available),...memo(k,available)});
  sleep(sleeping([k,k]),epoch,memo(k,available));
}
for (const [until,now] of [[0,0],[1.25,1],[1.25,1.25],[max,max-1],[max,max]])
  sleep(sleeping(undefined,until),now);

// SubmissionSettled accepts six open record variants. Its nested notify
// object is closed. isSettled looks only at status and can disagree with
// delivery when a settled record is incomplete.
function submission(value) {
  const record={state:active};
  const out=pi.deliverSignal(record,pi.SubmissionSettled,'notify',value,epoch);
  const settled=pi.isSettled(value);
  assert.ok(['delivered','invalid'].includes(out.result));
  if (out.record) {
    const read=pi.readSignal(out.record.memos,pi.SubmissionSettled,'notify');
    assert.deepEqual(read,{kind:'value',value});
    assert.equal(pi.deliverSignal(out.record,pi.SubmissionSettled,'notify',value,epoch).result,'duplicate');
  }
  submissions.push({value,settled,result:out.result});
}
const common={id:1,conversationId:2}, notify={taskId:4,key:'task/部署'};
for (const type of ['input','write','continue']) {
  for (const status of ['done','unanswered']) {
    const extra=status==='done' ? { ...(type!=='continue' && {entry:3}),...(type!=='write' && {answer:4}) }
      : {reason:'aborted'};
    const value={...common,type,status,...extra};
    submission(value);
    submission({...value,requestId:'demo',notify,extra:['kept',true,null]});
    for (const key of ['id','conversationId',...Object.keys(extra)]) {
      const missing={...value};
      delete missing[key];
      submission(missing);
      submission({...value,[key]:typeof value[key]==='number' ? '1' : false});
    }
    submission({...value,requestId:null});
    submission({...value,notify:{...notify,extra:true}});
    submission({...value,notify:{key:'missing'}});
    submission({...value,notify:{...notify,taskId:1.5}});
  }
}
const base={...common,type:'input',status:'unanswered',reason:'aborted'};
for (const entry of [3,0,-1,max,1.5,null,true,'3']) submission({...base,entry});
for (const patch of [{id:0},{id:-1},{id:max},{id:0.5},{id:true},{reason:''},{requestId:''},
  {notify:{taskId:0,key:''}},{notify:{taskId:2,key:false}},{notify:{taskId:2}},{notify:null},
  {notify:[]},{type:'other'},{status:'pending'},{status:'failed'},{status:'DONE'}]) submission({...base,...patch});
submission({});
submission({status:'done'});
submission({status:'unanswered'});

const sections={definitions,deliveries,reads,sleeps,submissions};
const total=Object.values(sections).reduce((n,rows)=>n+rows.length,0);
const elapsed=performance.now()-started;
for (const rows of Object.values(sections))
  assert.equal(new Set(rows.map(row=>JSON.stringify(row))).size,rows.length);
const content='{"revision":'+JSON.stringify(revision)+',"schemaTree":'+JSON.stringify(schemaTree)+',\n'+
  Object.entries(sections).map(([key,rows])=>'"'+key+'":[\n'+rows.map(row=>JSON.stringify(row)).join(',\n')+'\n]')
    .join(',\n')+'}\n';
const file=new URL('../hashish/internal/durable/testdata/pi-signals.json',import.meta.url);
if (mode==='--write') writeFileSync(file,content);
else assert.equal(readFileSync(file,'utf8')===content,true,'Pinned signal decisions changed');
console.log('Durable signals',total,'cases,',definitions.length,'definitions,',deliveries.length,'deliveries,',
  reads.length,'reads,',sleeps.length,'sleeps,',submissions.length,'submissions,',elapsed.toFixed(2),'ms',mode);
