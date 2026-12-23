// Run Pi's format-1 JSONL record parsers in isolation. No storage backend,
// npm installation, working tree reads or network access are needed.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4) {
  throw Error('Usage: node scripts/vroom-jsonl-codec-conformance.mjs <pi-repo> --check|--write');
}
const pin = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
const {revision} = pin, project = 'packages/durable', root = revision+':'+project;
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
}).trimEnd();
assert.equal(git('cat-file','-t',revision),'commit');
const tree = git('rev-parse','--verify',root);
assert.equal(tree,pin.projects[project].tree);
const source = git('cat-file','blob',root+'/src/storage/jsonl/storage.ts');
const ids = git('cat-file','blob',root+'/src/ids.ts');
function excerpt(ts,start,end) {
  const a = ts.indexOf(start), b = ts.indexOf(end,a);
  assert.ok(a>=0 && b>a,'Missing pinned definition '+start);
  return ts.slice(a,b);
}
const code = [
  excerpt(ids,'export function seqFromNumber','/** An identity string'),
  excerpt(source,'const FORMAT_VERSION','const RECLAIM_SUFFIX'),
  excerpt(source,'export class JsonlCorruptionError','/** `commit()` on a storage'),
  excerpt(source,'const isObject','const sidecarFileName'),
  excerpt(source,'const jsonLine','const errorFromFile'),
  excerpt(source,'const parseJson','/** Portable JSONL implementation'),
].join('\n').replace(/^export /gm,'');
const js = stripTypeScriptTypes(code);
assert.doesNotMatch(js,/\bimport\b|\bexport\b/);
const oracle = new Function('"use strict";\n'+js+
  '\nreturn {parseMainMarker,parseSidecarRecord,jsonLine,JsonlCorruptionError};')();
const cases = [], counts = {marker:0,sidecar:0};
function probe(target,input,limit='') {
  const line = typeof input==='string' ? input : JSON.stringify(input);
  let output = null;
  try {
    output = oracle.jsonLine(target==='marker'
      ? oracle.parseMainMarker(line,1)
      : oracle.parseSidecarRecord(line,'sidecar.jsonl',1));
    counts[target]++;
  } catch (err) {
    if (!(err instanceof oracle.JsonlCorruptionError)) throw err;
  }
  if (limit) assert.ok(output,'Additional V exclusions must be valid upstream');
  cases.push({target,line,output,...(limit ? {limit} : {})});
}

const marker=(...writes)=>({format:1,type:'commit',seq:1,writes});
const sidecar=payload=>({format:1,type:'record',seq:1,ordinal:0,payload});
const item=(type,id,extra={})=>({type,value:{id,...extra}});
const task=(id,state)=>item('task',id,{state});
const document=(id,content)=>({type:'document',id,content});
const base={kind:'base',version:1,value:{title:'Dispatch'}};
const delta={kind:'delta',version:2,ops:[['title','Returns']]};
const live={status:'pending'}, done={status:'terminal'};
const writes=[
  item('conversation',1),item('entry',2,{conversationId:1,kind:'pi.user',
    data:{text:'🌍\n\t“Dispatch” \\ "quoted" : [] {}',tags:['a',null,1.25]}}),
  item('submission',3),task(4,done),{type:'document.retire',id:5},
  {type:'task.sidecar',id:6,ordinal:0},{type:'document.create',record:{id:7},ordinal:1},
  {type:'document.change',id:7,ordinal:2},
];
const shapes=[undefined,null,false,true,'1',[],{},-1.5,-1,0,0.1,1,11,
  -Number.MAX_SAFE_INTEGER,Number.MAX_SAFE_INTEGER,-(2**53),2**53];
const targets=[['marker',marker(...writes)],['sidecar',sidecar(task(1,live))]];
for (const [target,valid] of targets) {
  for (const sample of [null,false,{},[],0,'true','"commit"','{','{}{}','{} junk','', '{,}',valid]) {
    probe(target,sample);
  }
  for (const key of Object.keys(valid)) {
    for (const bad of [...shapes,'commit','record']) probe(target,{...valid,[key]:bad});
  }
  probe(target,{metadata:{ignored:true},...valid});
  probe(target,'  \t'+JSON.stringify(valid).replace('"seq":1','"seq":1.0e+0')+'\r');
  probe(target,JSON.stringify(valid).replace('"seq":1','"seq":1,"seq":2'),'duplicate');
  probe(target,JSON.stringify(valid).replace('"seq":1','"seq":1,"\\u0073eq":2'),'duplicate');
  probe(target,JSON.stringify(valid).replace('"seq":1','"seq":1,\n"ok":true'),'line-feed');
}
probe('marker',sidecar(task(1,live)));
probe('sidecar',marker());
probe('marker',marker());
probe('marker',marker(...writes,{type:'unknown'}));
for (const input of [null,false,{},[],{type:'document.copy'},{type:1},...writes]) {
  probe('marker',marker(input));
}
for (const data of shapes) {
  for (const kind of ['conversation','entry','submission']) {
    probe('marker',marker(item(kind,data)));
    probe('marker',marker({type:kind,value:data}));
  }
  probe('marker',marker({type:'document.retire',id:data}));
  for (const kind of ['task.sidecar','document.change']) {
    probe('marker',marker({type:kind,id:data,ordinal:0}));
    probe('marker',marker({type:kind,id:1,ordinal:data}));
  }
  probe('marker',marker({type:'document.create',record:data,ordinal:0}));
  probe('marker',marker({type:'document.create',record:{id:data},ordinal:0}));
  probe('marker',marker({type:'document.create',record:{id:1},ordinal:data}));
  probe('marker',marker(task(data,done)));
  probe('sidecar',sidecar(task(data,live)));
  probe('sidecar',sidecar(document(data,base)));
  probe('sidecar',sidecar(document(7,data)));
  for (const content of [base,delta]) {
    for (const key of Object.keys(content)) {
      probe('sidecar',sidecar(document(7,{...content,[key]:data})));
    }
  }
}
for (const state of [...shapes,live,done,{status:'sleeping'},{status:0}]) {
  probe('marker',marker(task(4,state)));
  probe('sidecar',sidecar(task(4,state)));
}
for (const body of [base,delta,{...base,value:[]},{...delta,ops:[null]},{...base,kind:'patch'}]) {
  probe('sidecar',sidecar(document(7,body)));
}
for (const raw of ['{"name":1,"name":2}','{"name":1,"\\u006eame":2}','1e999','"\\ud800"']) {
  const limit = raw.startsWith('{') ? 'duplicate' : raw==='1e999' ? 'nonfinite' : 'surrogate';
  probe('marker',JSON.stringify(marker(item('entry',1,{data:0}))).replace('"data":0','"data":'+raw),limit);
  probe('sidecar',JSON.stringify(sidecar(document(1,{...base,value:{data:0}}))).replace('"data":0','"data":'+raw),limit);
}
const path = new URL('../hashish/internal/durable/testdata/pi-jsonl-codec.json',import.meta.url);
const data = '{"revision":'+JSON.stringify(revision)+',"tree":'+JSON.stringify(tree)+',"cases":[\n'+
  cases.map(row=>JSON.stringify(row)).join(',\n')+'\n]}\n';
if (mode==='--write') writeFileSync(path,data);
else assert.equal(readFileSync(path,'utf8'),data);
console.log('Durable JSONL codec',cases.length,'cases,',counts.marker,'markers and',counts.sidecar,
  'sidecars accepted upstream,',cases.filter(row=>row.limit).length,'additional V refusals',mode);
