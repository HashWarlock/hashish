// Invoke the reviewed Pi launcher and action paths on a fake terminal.
// No bundle, native opener, clipboard, network or real path lookup runs.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if(!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tui-action-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const root=revision+':packages/chord';
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
const source=name=>stripTypeScriptTypes(git('cat-file','blob',root+'/src/node/tui/'+name+'.ts'),
  {mode:'strip'}).replace(/^import .*;$/gm,'');
const port=`
  testPort(post) {
    this.#sandbox={post,terminate(){}};
    return {
      start:(id,r)=>this.#answer(id,r),
      asking:()=>!!this.#prompt,
      key:this.#onInput,
    };
  }`;
const fake=`
  let now=0, fs;
  const Date={now:()=>now},process={platform:'linux'},constants={O_RDONLY:0,O_NOFOLLOW:1,O_NONBLOCK:2};
  export function init(value){now=0;fs=value}
  export function tick(n){now=n}
  const posix={resolve:s=>s,basename:s=>s.split('/').at(-1),dirname:s=>s.slice(0,s.lastIndexOf('/'))};
  const realpath=async p=>{fs.calls++;return p};
  const stat=async p=>({dev:1n,ino:2n});
  const open=async(p,flags)=>{
    if(flags!==3)throw Error('unexpected open mode');
    return {
      stat:async()=>({dev:1n,ino:fs.changed?3n:2n,isFile:()=>true,size:BigInt(fs.data.length)}),
      read:async(b,offset,n)=>{fs.reads++;return {bytesRead:fs.data.copy(b,offset,offset,offset+Math.min(n,2))}},
      close:async()=>{fs.closed++},
    }
  };
`;
const js=[fake,source('filter'),source('actions'),source('pipe'),
  source('launcher').replace('class Launcher {','class Launcher {'+port),'export {Launcher}'].join('\n');
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const cases=[];
async function check(kind,input,answer,changed=false){
  const id=cases.length+1, effects=[], posts=[];
  const fs={calls:0,reads:0,closed:0,data:Buffer.from(input==='empty.bin'?[]:[0,1,255,97,0]),changed};
  pi.init(fs);
  const output={columns:80,rows:24,write(s){
    if(!s.startsWith('\x1b]52;'))return;
    assert.match(s,/^\x1b\]52;c;[A-Za-z0-9+/=]+\x07$/);
    effects.push(Buffer.from(s.slice(7,-1),'base64').toString());
  }};
  const client=new pi.Launcher(new URL('https://example.test'),'test',{
    input:{},output,opener:async href=>{effects.push(href)},
  });
  const ctl=client.testPort(m=>{if(m.kind!=='resize')posts.push(m)});
  const request=kind==='copy'?{kind,text:input}:kind==='open'?{kind,url:input}:{kind,path:'/review/'+input};
  const promise=ctl.start(id,request);
  const asked=ctl.asking();
  assert.equal(fs.calls,0);
  if(asked){
    pi.tick(299);ctl.key('y');
    assert.ok(ctl.asking());
    assert.deepEqual(effects,[]);
    pi.tick(300);ctl.key(answer);
  }
  await promise;
  assert.equal(posts.length,1);
  const reply=posts[0];
  assert.equal(reply.id,id);
  if(kind==='attach'){
    assert.equal(fs.calls,answer==='y'?1:0);
    assert.equal(fs.closed,fs.calls);
    if(changed||answer!=='y')assert.equal(fs.reads,0);
    if(changed)assert.equal(reply.kind,'refused');
  }
  if(['copy','open'].includes(kind)&&asked){
    const yes=['y','Y'].includes(answer);
    assert.equal(effects.length,yes?1:0);
    if(yes && kind==='copy')assert.equal(effects[0],input);
    assert.equal(reply.value,yes);
  }
  cases.push({id,kind,input,answer,asked,changed,effects,
    wire:reply.kind==='refused'?'':pi.launcherFrame(reply).toString('hex')});
}
for(const answer of ['y','Y','n','yes','y\n',' ']){
  await check('copy','Billing ready',answer);
  await check('open','https://billing.example',answer);
}
for(const value of ['one\ntwo','東京 😀','status\x1b[0m','not\u202etrusted','hidden\x00text'])
  await check('copy',value,'y');
for(const url of ['https://example.test/path?a=1&b=2','http://localhost:8080/report#review',
  'https://user@example.test/','javascript:void(0)','file:///notes','https://bad.test:99999/'])
  await check('open',url,'y');
await check('attach','notes.bin','n');
await check('attach','notes.bin','y');
await check('attach','empty.bin','y');
await check('attach','notes.bin','y',true);
const file=new URL('../hashish/internal/roomterminal/testdata/pi-tui-action.json',import.meta.url);
const text=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--check')assert.equal(readFileSync(file,'utf8'),text);
else writeFileSync(file,text);
console.log('Pi launcher actions',cases.length,'requests,',cases.filter(c=>c.wire).length,
  'exact reply frames,',cases.filter(c=>!c.wire).length,'refusals');
