// Replay the pinned Commands tests against V. The adapter maps a JSON
// pipe to the real private Vroom server, held objects and generated HTML.
import assert from 'node:assert/strict';
import {spawn,execFileSync} from 'node:child_process';
import {once} from 'node:events';
import {mkdir,mkdtemp,rm,symlink,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as sleep} from 'node:timers/promises';
import {isDeepStrictEqual} from 'node:util';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {integration} from './lib-pinned-react.mjs';

const dir=await mkdtemp(join(tmpdir(),'hashish-command-keys-'));
const exe=resolve(process.env.HASHISH_COMMAND_KEYS||join(dir,'driver'));
const test=name=>source('plugins/commands/test/'+name+'.test.ts');
const run=(op,q)=>JSON.parse(execFileSync(exe,['edit'],{
  input:JSON.stringify({op,...q})+'\n',encoding:'utf8',timeout:15000,
}));
const json=JSON.stringify;
const tests=[];
const suite={assert,describe:(_,body)=>body(),it:(name,fn)=>{fn();tests.push(name)}};

function editing(){
  const edit=op=>(entries,command,key='',args)=>{
    const next=run(op,{text:json(entries),command,key,args:json(args)});
    // A JSON boundary has no JS identity. Reuse an unchanged input.
    return isDeepStrictEqual(next,entries)?entries:next;
  };
  const api={
    withKey:edit('add'),withKeyArgs:edit('add'),withoutOwnKey:edit('own'),
    withKeyRemoved:edit('remove'),withKeyRestored:edit('restore'),withoutEntry:edit('reset'),
    readEntries:text=>run('read',{text}),
    changesBetween:(before,after)=>run('diff',{text:json(before),other:json(after)})
      .map(row=>({before:undefined,after:undefined,...row})),
  };
  evaluate(test('key-entries'),{...suite,...api});
  assert.equal(tests.length,6);
  evaluate(test('keybindings-file'),{...suite,entriesOf:value=>run('file',{text:json(value)})});
  assert.equal(tests.length,11);
  const {parseKey}=evaluate(source('src/api/v1/shared/key-names.ts'),{},'{parseKey}');
  const pi=evaluate(source('plugins/commands/key-entries.ts'),{parseKey},'{'+Object.keys(api).join(',')+'}');
  let entries={};
  for(const [method,...args] of [
    ['withKeyRemoved','mod+t'],['withKeyArgs','mod+t',null],['withKeyArgs','MOD+T',false],
    ['withKeyArgs','mod+shift+t',{n:1,list:[false,'s']}],['withKeyArgs','SHIFT+MOD+T',0],
    ['withoutOwnKey','mod+t'],['withKey','mod+t'],['withoutEntry'],
  ]) {
    const next=api[method](entries,'open',...args);
    assert.deepEqual(next,pi[method](entries,'open',...args));
    entries=next;
  }
}

async function testServer({admin}){
  const proc=spawn(exe,[admin.folder],{stdio:['pipe','pipe','inherit']});
  const exit=once(proc,'exit');
  const lines=createInterface({input:proc.stdout})[Symbol.asyncIterator]();
  const next=async()=>{
    const line=await lines.next();
    assert.equal(line.done,false,'Vroom listener stopped');
    return JSON.parse(line.value);
  };
  const errors=[];
  async function read(person,op){
    proc.stdin.write(json({person,op})+'\n');
    const answer=await next();
    if(answer.code)throw Object.assign(new Error(answer.code),{code:answer.code});
    errors.splice(0,errors.length,...answer.errors);
    return answer.value;
  }
  const {dataDir}=await next();
  return {
    dataDir,errors,
    async client(person){
      return {async get(op){
        await read(person,op);
        return Object.fromEntries(['keys','admin','layers'].map(k=>[k,async()=>(await read(person,op))[k]]));
      }};
    },
    host:{async registry(){
      return {value:{config:{async check(){
        const {file}=await read('owner','status');
        return {checked:file.pending.length===0,files:[file]};
      }}}};
    }},
    async close(){
      proc.stdin.end();
      const [code]=await exit;
      assert.equal(code,0);
    },
  };
}

async function servers(){
  const config=source('src/api/v1/shared/config-report.ts');
  const layer=source('src/api/v1/shared/config-layer.ts');
  const {configSourceText}=evaluate(layer.slice(layer.indexOf('export function configSourceText'),layer.indexOf('export const ConfigProblem')),
    {},'{configSourceText}');
  const {configReportLines}=evaluate(config.slice(config.indexOf('const LAYER_LABELS')),{configSourceText},'{configReportLines}');
  const cases=[];
  let start,end;
  evaluate(test('pi-keys-server'),{
    ...suite,it:(name,fn)=>cases.push({name,fn}),beforeEach:fn=>{start=fn},afterEach:fn=>{end=fn},
    mkdir,mkdtemp,rm,symlink,writeFile,tmpdir:()=>dir,join,isDeepStrictEqual,configReportLines,context:{},
    isChordError:e=>e instanceof Error&&!!e.code,PiKeys:'defaults',PiKeysFile:'status',ServerRuntime:'runtime',
    owner:async()=>'owner',person:async(_,p)=>p.name.toLowerCase(),onlyBuiltIns:(...names)=>names,
    KEYS_REPORTER:'pi.commands.keys',within:what=>what,testServer,
    async until(read,ok,what){
      for(let i=0;i<100;i++){
        const value=await read();
        if(ok(value))return value;
        await sleep(10);
      }
      assert.fail(what);
    },
  });
  assert.equal(cases.length,9);
  for(const {name,fn} of cases){
    await start();
    try {await fn();tests.push(name)} finally {await end()}
  }
}

async function caps(){
  const {transformSync}=integration('esbuild');
  const tsx=source('plugins/commands/test/key-caps.test.tsx');
  const names=source('src/api/v1/shared/key-names.ts');
  const events=source('src/api/v1/web/key-events.ts');
  const {parseKey}=evaluate(names,{},'{parseKey}');
  const markup={};
  // Prepare V markup for the literal keys in the pinned cases. The
  // original assertions run in Chromium against the resulting DOM.
  for(const [,text] of tsx.matchAll(/"([^"\n]+)"/g)){
    const parsed=parseKey(text);
    if(!parsed.steps)continue;
    for(const apple of [false,true])for(const style of ['','rows']){
      markup[json([parsed.steps,apple,style])]=run('caps',{text,apple,style});
    }
  }
  const harness=`
    const completed=[];
    const describe=(_,fn)=>fn();
    const it=(name,fn)=>{fn();completed.push(name)};
    const assert={
      fail:message=>{throw Error(message)},ok:ok=>{if(!ok)throw Error('missing cap')},
      equal:(a,b)=>{if(a!==b)throw Error(JSON.stringify([a,b]))},
      deepEqual:(a,b)=>assert.equal(JSON.stringify(a),JSON.stringify(b)),
    };
    const renderToStaticMarkup=value=>value;
    const mount=(Component,props)=>Component(props);
    const KeyCaps=({steps,apple,className=''})=>{
      const result=window.markup[JSON.stringify([steps,apple,className])];
      if(!result)throw Error('Missing V output');
      return result;
    };
  `;
  const bundle=transformSync([names,events,harness,tsx,'window.completed=completed;'].join('\n')
    .replace(/^import [^;]+;/gm,'').replace(/^export /gm,''),{loader:'tsx',jsxFactory:'mount',target:'es2022'}).code;
  assert.doesNotMatch(bundle,/\bimport\s*[('"]|\brequire\s*\(/);
  const browser=await integration('playwright').chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  try{
    const page=await browser.newPage({serviceWorkers:'block'});
    await page.route('**/*',route=>route.abort());
    const errors=[];
    page.on('pageerror',error=>errors.push(error.message));
    await page.evaluate(data=>{window.markup=data},markup);
    await page.addScriptTag({content:bundle});
    assert.deepEqual(errors,[]);
    const finished=await page.evaluate(()=>window.completed);
    assert.equal(finished.length,5);
    tests.push(...finished);
  }finally{await browser.close()}
}

try{
  if(!process.env.HASHISH_COMMAND_KEYS)execFileSync(resolve('.tools/v/v'),
    ['-cc','gcc','-cflags','-pipe','-o',exe,'test/integration/command_keys'],{stdio:'inherit'});
  editing();
  console.log('6 editor and 5 file callbacks, plus 8 differential edits passed.');
  await servers();
  console.log('9 live server callbacks passed.');
  await caps();
  console.log('5 Chromium key cap callbacks passed. Total pinned Commands callbacks',tests.length);
}finally{await rm(dir,{recursive:true,force:true})}
