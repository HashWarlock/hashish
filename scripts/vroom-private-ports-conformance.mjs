// Replay the pinned owner check, constrained schemas and in-memory test carrier.
// Addresses and IDs are carrier-specific. Compare identity across changes instead.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
assert.equal(git('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const file=path=>git('cat-file','blob',tree+'/'+path+'.ts');
function tail(source,key) {
  const pos=source.indexOf(key);
  assert.ok(pos>=0);
  return source.slice(pos);
}
const contract=file('plugins/ports/contract');
const code=[
  ...['Port','NAME_MAX','ForwardName'].map(k=>tail(contract,'const '+k+' =').split('\n')[0]),
  tail(file('plugins/ports/owner'),'async function ownerOf('),
  tail(file('test/plugins/ports-carrier/server'),'const READY:'),
  tail(file('plugins/ports/forwards-on'),'function byPort(').split('\n}')[0]+'\n}',
].join('\n');
const {Port,ForwardName,ownerOf,testCarrier,byPort}=Function(
  'int','str','Box','OwnerAccess','callerKeyOf','forbidden','messages','invalid',
  stripTypeScriptTypes(code)+'\nreturn {Port,ForwardName,ownerOf,testCarrier,byPort};')(
    meta=>n=>Number.isInteger(n)&&n>=meta.min&&n<=meta.max,
    meta=>name=>name.length<=meta.max && new RegExp(meta.pattern).test(name),
    {name:'box'}, {}, ()=> 'person', ()=>Error('denied'), {message:()=>''}, ()=>Error('unavailable'));
const carrier=testCarrier();
const box='box';
const rows=[];
const person={kind:'person',person:'owner'};
const ids=new Map();
const idOf=s=>{ if(!ids.has(s)) ids.set(s,ids.size+1); return ids.get(s); };
async function step(action,port,name,role='owner') {
  const entry={action,port,role,provided:name!==undefined,label:name??'',accepted:false,id:0};
  const caller=role==='agent'?{kind:'session'}:person;
  let owner;
  try {owner=await ownerOf(caller,{get:async()=>({owner:{value:role==='owner'}})});}
  catch(e) {assert.equal(e.message,'denied');}
  if(owner && action==='open' && Port(port) && ForwardName(name??'')) {
    const f=await carrier.open(box,{port,name,opened:{kind:'person',person:owner}});
    assert.equal(f.public,false);
    assert.equal(f.publicUrl,null);
    assert.ok(f.url);
    entry.id=idOf(f.forward);
    entry.accepted=true;
  } else if(owner && action==='close') {
    const found=(await carrier.read(box)).forwards.find(f=>f.port===port);
    if(found) {
      await carrier.close(box,found.forward);
      entry.id=idOf(found.forward);
      entry.accepted=true;
    }
  }
  const current=byPort((await carrier.read(box)).forwards);
  entry.rows=current.map(f=>({id:idOf(f.forward),name:f.name,port:f.port}));
  rows.push(entry);
}
for(const role of ['viewer','admin','agent','owner'])await step('open',5173,'web',role);
for(const port of [-1,0,65536,65535,1,8080])await step('open',port);
for(const name of [undefined,'rename','', 'a'.repeat(40),'b'.repeat(41),'🌐'.repeat(20),'🌐'.repeat(21),'a\nb','\x7f','a\0b'])await step('open',5173,name);
for(const role of ['viewer','admin','agent','owner'])await step('close',5173,undefined,role);
await step('close',5173);
await step('open',5173,'web');
for(const port of [65535,8080,1,5173])await step('close',port);
const out=new URL('../hashish/internal/roomports/testdata/pi-private-ports.json',import.meta.url);
const expected=JSON.stringify({revision,rows},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected);
console.log('Vroom private ports',rows.length,'steps,',ids.size,'distinct routes');
