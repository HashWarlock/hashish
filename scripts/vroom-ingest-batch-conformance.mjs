// Node 24. Compile Pi's three telemetry schemas with its pinned validator.
// Only schema declarations and pure validation run. No host or transport.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-ingest-batch-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8', env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
const root = revision+':packages/';
assert.equal(git('rev-parse','--verify',root+'chord').trim(), projects['packages/chord'].tree);
const batchPath = 'chord/src/telemetry-ingest/batch.ts';
const batch = git('cat-file','blob',root+batchPath);
const schemaTree = git('rev-parse','--verify',root+'schema/src').trim();
const start = batch.indexOf('export const PAGE_BATCH_SPANS');
const end = batch.indexOf('const Server = hostKind(');
assert.ok(start > 0 && end > start);
const sources = new Map([['pin:/batch.ts',[
  'import { arr, int, lit, num, obj, opt, str, union } from "./chord/src/contracts/schema.ts";',
  'export { compile } from "./schema/src/index.ts";',
  batch.slice(start,end), 'export { RECEIPT };',
].join('\n')]]);
for (const file of ['chord/src/contracts/schema',
  ...['index','builders','validator','checks','resolver','shared','annotations','coerce','compiler','explain']
    .map(path=>'schema/src/'+path)]) {
  sources.set('pin:/'+file+'.ts',git('cat-file','blob',root+file+'.ts'));
}
const hooks = registerHooks({
  resolve(specifier,{parentURL}) {
    const url = specifier === '@earendil-works/pi-schema' ? 'pin:/schema/src/index.ts'
      : new URL(specifier,parentURL).href;
    assert.ok(sources.has(url),'Unexpected schema dependency '+url);
    return {url,shortCircuit:true};
  },
  load(url) {
    return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
  },
});
const pi = await import('pin:/batch.ts').finally(()=>hooks.deregister());
const validators = {
  page:pi.compile(pi.PageBatch),worker:pi.compile(pi.WorkerBatch),receipt:pi.compile(pi.RECEIPT),
};
assert.deepEqual([pi.PAGE_BATCH_SPANS,pi.WORKER_BATCH_ROWS],[100,1000]);

// Recipes keep the file small. Expand independently before each validator.
const repeat = (n,s='x') => ({$text:[n,s]});
const fill = (n,item) => ({$items:[n,item]});
const attrs = n => ({$fields:n});
function expand(v) {
  if (Array.isArray(v)) return v.map(expand);
  if (v === null || typeof v !== 'object') return v;
  if ('$text' in v) return v.$text[1].repeat(v.$text[0]);
  if ('$items' in v) return Array(v.$items[0]).fill(expand(v.$items[1]));
  if ('$fields' in v) return Object.fromEntries(Array.from({length:v.$fields},(_,i)=>['k'+i,i]));
  if ('$number' in v) return Number(v.$number);
  return Object.fromEntries(Object.entries(v).map(([k,value])=>[k,expand(value)]));
}
const cases = [];
function add(target,name,value,limit='') {
  const accepted = validators[target].check(expand(value));
  if (limit) assert.ok(accepted,'Local limit must be an intentional tightening');
  cases.push({target,name,value,accepted,...(limit?{limit}:{})});
}
const receipt = {written:1,dropped:0};
const event = {name:'queued',timeMs:1.25,attributes:{}};
const link = {traceId:'t:2',spanId:'s:2'};
const error = {name:'Error',message:'Synthetic failure'};
const span = {id:'s:1',traceId:'t:1',name:'queue',startedMs:1.5,endedMs:2,
  attributes:{},events:[],links:[],status:{status:'ok'}};
const metric = {intervalMs:10000,name:'vroom.turns',kind:'counter',attributes:{},count:1,sum:2,min:2,max:2};
const page = {spans:[]}, worker = {spans:[],metrics:[]};
function shapes(addCase,base) {
  addCase('valid',base);
  for (const v of [null,false,0,'',[]]) addCase('wrong type',v);
  addCase('extra',{...base,extra:'unrecognized'});
  for (const name of Object.keys(base)) {
    const missing = {...base};
    delete missing[name];
    addCase('missing '+name,missing);
    for (const v of [null,{},false,[],'0',0]) addCase('type of '+name,{...base,[name]:v});
    addCase('replaced '+name,{...missing,extra:base[name]});
  }
}
const wrap = (target,section,make) => (name,value) => add(target,section+' '+name,make(value));
const idCases = max => ['', '!', '~', 'browser:demo:1', 'a b', '\t', 'A\n', 'é','\x7f','運転',
  repeat(max),repeat(max+1),null,2];
const textCases = max => ['', ' ', 'a\n', '\u0000', '\u001f', '\u007f', '\u0080', '\u009f',
  '\u00a0', '\u2028','\u2029','café',repeat(max),repeat(max+1),repeat(max,'🧭'),repeat(max+1,'🧭')];
const numbers = [-1,-0.25,0,0.5,1,9007199254740992,'1',false,null,{},[],
  ...['NaN','Infinity','-Infinity'].map($number=>({$number}))];
const attrCases = [[],null,false,'',0,{x:null},{x:[]},{x:[1,'s',-2.5]},{x:[false]},{x:[null]},
  {x:[[1]]},{x:{}},{x:false},{x:-1},{x:{$number:'Infinity'}},{x:[{$number:'NaN'}]},
  {x:'\u0000\t\n'},{x:repeat(4096)},{x:repeat(4097)},{x:repeat(65536,'🧭')},{x:repeat(65537)},
  {x:[repeat(65537)]},{['__proto__']:'ordinary',constructor:1,toString:true},
  ...textCases(64).filter(k=>typeof k==='string').map(k=>({[k]:true})),
  ...[64,65].map(n=>({['🧭'.repeat(n)]:true})),
];
for (const [target,base] of Object.entries({page,worker,receipt})) {
  shapes(wrap(target,'root',v=>v),base);
}
for (const key of Object.keys(receipt)) {
  for (const v of numbers) add('receipt',key,{...receipt,[key]:v});
}
add('page','metrics forbidden',worker);
for (const target of ['page','worker']) {
  const web = target === 'page', base = web?page:worker;
  const rootMax = web?100:1000, nameMax = web?128:1024, idMax = web?128:256;
  const one = value=>({...base,spans:[value]});
  const probe = (key,value)=>add(target,'span '+key,one({...span,[key]:value}));
  shapes(wrap(target,'span',one),span);
  shapes(wrap(target,'event',v=>one({...span,events:[v]})),event);
  shapes(wrap(target,'link',v=>one({...span,links:[v]})),link);
  shapes(wrap(target,'error',v=>one({...span,status:{status:'error',error:v}})),error);
  for (const n of [rootMax,rootMax+1]) add(target,'span count '+n,{...base,spans:fill(n,span)});
  add(target,'all optional fields',one({...span,parentId:'s:2',events:[event],links:[{...link,attributes:{}}],
    status:{status:'error',error}}));
  for (const key of ['id','traceId','parentId']) for (const v of idCases(idMax)) probe(key,v);
  for (const key of ['traceId','spanId']) for (const v of idCases(idMax)) probe('links',[{...link,[key]:v}]);
  for (const name of textCases(nameMax)) {
    probe('name',name);
    probe('events',[{...event,name}]);
  }
  for (const v of numbers) {
    probe('startedMs',v);
    probe('endedMs',v);
    probe('events',[{...event,timeMs:v}]);
  }
  for (const v of [{},{status:'ok'},{status:'error'},{status:'unknown'},{status:'ok',error},
    {status:'ok',a:true},{status:'error',a:true},{status:'error',error:null}]) probe('status',v);
  for (const [key,max] of [['name',64],['message',500]]) {
    for (const v of textCases(max)) probe('status',{status:'error',error:{...error,[key]:v}});
  }
  for (const [key,max,row] of [['events',web?16:1024,event],['links',web?8:256,link]]) {
    for (const n of [max,max+1]) probe(key,fill(n,row));
  }
  const max = web?32:256;
  for (const attributes of [...attrCases,attrs(max),attrs(max+1),...textCases(256).map(x=>({x}))]) {
    probe('attributes',attributes);
    probe('events',[{...event,attributes}]);
    probe('links',[{...link,attributes}]);
  }
  for(let i=0;i<160;i++) {
    const ch = String.fromCodePoint(i);
    probe('id','a'+ch);
    probe('name','a'+ch);
    probe('attributes',{['k'+ch]:ch});
  }
}
const measure = (name,v)=>add('worker','metric '+name,{...worker,metrics:[v]});
shapes(measure,metric);
for (const key of ['intervalMs','count','sum','min','max']) {
  for (const v of numbers) measure(key,{...metric,[key]:v});
}
for (const kind of ['counter','upDownCounter','histogram','up_down_counter','gauge','']) measure('kind',{...metric,kind});
for (const [key,max] of [['unit',64],['name',256]]) {
  for (const v of [...textCases(max),null,1]) measure(key,{...metric,[key]:v});
}
for (const attributes of [...attrCases,attrs(64),attrs(65)]) measure('attributes',{...metric,attributes});
for (const n of [1000,1001]) add('worker','metric count '+n,{...worker,metrics:fill(n,metric)});
add('worker','independent row limits',{spans:fill(1000,span),metrics:fill(1000,metric)});
for (const n of [65536,65537]) {
  add('worker','vector '+n,{...worker,spans:[{...span,attributes:{x:fill(n,1)}}]},n>65536?'vector':'');
}
add('worker','total values',{...worker,spans:fill(4,{...span,attributes:{x:fill(65536,1)}})},'values');
add('worker','total bytes',{...worker,spans:fill(64,{...span,attributes:{x:repeat(65536)}})},'bytes');
const bytes = '{"revision":'+JSON.stringify(revision)+',"schemaTree":'+JSON.stringify(schemaTree)+
  ',"cases":[\n'+cases.map(c=>JSON.stringify(c)).join(',\n')+'\n]}\n';
const file = new URL('../hashish/internal/telemetry/testdata/pi-ingest-batch.json',import.meta.url);
if (mode === '--write') writeFileSync(file,bytes);
else assert.equal(readFileSync(file,'utf8')===bytes,true,'Pinned ingest batch decisions changed');
for (const name of Object.keys(validators)) {
  const rows = cases.filter(c=>c.target===name);
  console.log(name,rows.length,'cases,',rows.filter(c=>c.accepted).length,'Pi accepted,',
    rows.filter(c=>c.limit).length,'additional V limits',mode);
}
