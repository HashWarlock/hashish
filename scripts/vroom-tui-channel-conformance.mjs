// Execute the pinned channel, terminal, LinkEnd and frame splitter in Node 24.
// The in-memory launcher cannot execute scripts, open sockets or access files.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tui-channel-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':packages/chord';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
function source(path,imports={}) {
  const text=git('cat-file','blob',root+'/src/'+path);
  let js=stripTypeScriptTypes(text,{mode:'strip'});
  for (const [name,url] of Object.entries(imports)) {
    assert.ok(js.includes('from "'+name+'"'));
    js=js.replace('from "'+name+'"','from "'+url+'"');
  }
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|\bfrom\s+["'](?!data:)/);
  return 'data:text/javascript;base64,'+Buffer.from(js).toString('base64');
}
const {SandboxChannel}=await import(source('tui/channel.ts',{
  '../link/link.ts':source('link/link.ts'),'./frames.ts':source('tui/frames.ts'),
}));
const {BridgeTerminal}=await import(source('tui/terminal.ts'));
// The launcher checks exactly the bytes exchanged in each send. Use the
// pinned tests' inert frame builder, without importing the sandbox runtime.
const {FrameReader}=await import(source('node/tui/pipe.ts'));
const tests=git('cat-file','blob',root+'/test/node/tui/pipe.test.ts');
const start=tests.indexOf('function frame('),stop=tests.indexOf('describe(',start);
assert.ok(start>=0&&stop>start);
const code=stripTypeScriptTypes('export '+tests.slice(start,stop),{mode:'strip'});
const {frame}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'));
const cases=[];
const normalize=o=>o.bytes?{...o,bytes:[...o.bytes]}:o;
async function replay(name,script) {
  let dispatch,observations;
  const links=new Map(),subscriptions=new Map(),steps=[];
  const note=(kind,fields={})=>observations.push({kind,...fields});
  const channel=new SandboxChannel({
    start:{base:'v1',combined:'',columns:80,rows:24,colors:'256',mode:'dark',locales:['en']},
    onMessage:fn=>dispatch=fn,
    send:msg=>note('send',{sent:normalize(msg)}),
    evaluate:()=>assert.fail('Unexpected script'),
  });
  const terminal=new BridgeTerminal(channel);
  for (const event of script) {
    const {kind,label,socket,message,request}=event;
    observations=[];
    const link=links.get(socket);
    switch (kind) {
      case 'dispatch':
        dispatch(message.bytes?{...message,bytes:Uint8Array.from(message.bytes)}:message);
        break;
      case 'bind_input':
        subscriptions.set(label,terminal.onInput(data=>note('input',{label,data})));
        break;
      case 'bind_resize':
        subscriptions.set(label,terminal.onResize(()=>note('resize',{label,columns:terminal.columns,rows:terminal.rows})));
        break;
      case 'remove':subscriptions.get(label)();break;
      case 'write':terminal.write(event.data);break;
      case 'outdated':channel.outdated();break;
      case 'exit':channel.exit(event.code);break;
      case 'request': {
        const answer=channel.request(request);
        const {id}=observations.at(-1).sent;
        answer.then(value=>{
          const reply=value?.bytes instanceof Uint8Array ? {kind:'attached',id,...normalize(value)} : {kind:'reply',id,value};
          note('settle',{label,reply});
        },err=>note('settle',{label,reply:{kind:'refused',id,message:err.message}}));
        break;
      }
      case 'open': {
        const opened=channel.openSocket({
          opened:()=>{
            note('opened',{label});
            if(event.early)opened.send(Uint8Array.of(20));
            if(event.abort)opened.close();
          },
          received:()=>note('received',{label}),
        });
        assert.equal(observations.at(-1).sent.socket,socket);
        links.set(socket,opened);
        break;
      }
      case 'send':link.send(Uint8Array.from(event.bytes));break;
      case 'listen':link.onMessage(bytes=>{
        note('deliver',{label,bytes:[...bytes]});
        if(event.abort)link.close();
      });break;
      case 'watch':link.onClose(()=>note('closed',{label}));break;
      case 'close':link.close();break;
      default:throw Error(kind);
    }
    await Promise.resolve();
    steps.push({event,columns:terminal.columns,rows:terminal.rows,observations});
  }
  cases.push({name,steps});
}

const dispatch=(kind,fields={})=>({kind:'dispatch',message:{kind,...fields}});
const input=data=>dispatch('input',{data});
const resize=(columns,rows)=>dispatch('resize',{columns,rows});
const bind=(kind,label)=>({kind:'bind_'+kind,label});
const remove=label=>({kind:'remove',label});
const ask=(label,kind,fields={})=>({kind:'request',label,request:{kind,...fields}});
const open=(socket,opts={})=>({kind:'open',socket,label:'link'+socket,...opts});
const opened=socket=>dispatch('socket_opened',{socket});
const dropped=socket=>dispatch('socket_closed',{socket});
const receive=(socket,...bytes)=>dispatch('socket_message',{socket,bytes});
const send=(socket,...bytes)=>({kind:'send',socket,bytes});
const listen=(socket,label,abort=false)=>({kind:'listen',socket,label,abort});
const watch=(socket,label)=>({kind:'watch',socket,label});
const close=socket=>({kind:'close',socket});
await replay('terminal input and resize',[
  input('discarded'),bind('input','a'),bind('input','b'),input('\x1b[A'),remove('a'),input('é🙂\r\n'),
  remove('a'),bind('input','c'),input(''),remove('b'),remove('c'),input('q'),resize(40,20),
  bind('resize','x'),bind('resize','y'),resize(100,60),resize(100,60),remove('x'),resize(1,1),
  remove('y'),resize(120,38),{kind:'write',data:''},{kind:'write',data:'\x1b[32mBuild ✓\x1b[0m'},
  {kind:'outdated'},{kind:'exit',code:130},
]);
await replay('interleaved request and socket identifiers',[
  ask('hash','base'),open(2),ask('script','fetch',{path:'/bundle.js'}),
  ask('file','attach',{path:'notes.txt'}),open(5),ask('clip','copy',{text:'a\nb'}),
  ask('url','open',{url:'https://example.invalid'}),dispatch('reply',{id:2,value:true}),
  dispatch('attached',{id:4,name:'notes.txt',bytes:[0,127,255]}),opened(5),
  dispatch('reply',{id:6,value:true}),dispatch('refused',{id:7,message:'Cancelled'}),
  dispatch('reply',{id:1,value:'v2'}),dispatch('reply',{id:1,value:'stale'}),
  dispatch('refused',{id:4,message:'stale'}),dispatch('reply',{id:3,value:{text:'inert'}}),
  dispatch('reply',{id:50,value:false}),ask('declined','attach',{path:'missing'}),
  dispatch('reply',{id:8,value:null}),dropped(2),close(5),
]);
await replay('buffer until open and delivery until listeners',[
  open(1),send(1,1,2),send(1),send(1,255),receive(1,10),receive(1,11),opened(1),
  listen(1,'a'),receive(1,12),listen(1,'b'),receive(1),send(1,3),opened(1),watch(1,'x'),
  watch(1,'y'),close(1),send(1,90),receive(1,90),opened(1),dropped(1),close(1),watch(1,'late'),
]);
await replay('remote loss, late callbacks and replacement',[
  open(1),watch(1,'old'),send(1,1),receive(1,2),dropped(1),listen(1,'old'),watch(1,'late'),
  open(2),watch(2,'current'),opened(1),receive(1,1),dropped(1),opened(2),listen(2,'current'),
  receive(2,4),send(2,5),dropped(2),dropped(2),close(2),
]);
await replay('simultaneous relays',[
  open(1),open(2),send(1,1),send(2,2),receive(2,3),opened(2),send(2,4),opened(1),
  receive(1,5),listen(1,'a'),listen(2,'b'),close(1),send(2,6),close(2),
]);
for (const flag of ['early','abort']) {
  await replay('reentrant '+flag+' on opened',[
    open(1,{[flag]:true}),send(1,1),send(1,2),watch(1,'x'),opened(1),send(1,3),close(1),
  ]);
}
await replay('close during backlog delivery',[
  open(1),opened(1),watch(1,'x'),receive(1,1),receive(1,2),listen(1,'first',true),receive(1,3),close(1),
]);
const steps=cases.flatMap(c=>c.steps);
const obs=steps.flatMap(s=>s.observations);
assert.equal(obs.filter(x=>x.kind==='settle').length,6);
assert.equal(obs.filter(x=>x.kind==='closed').length,8);
const packets=[];
const reader=new FrameReader();
for(const {sent} of obs.filter(o=>o.kind==='send')) {
  const {data,bytes,...header}=sent;
  const wire=frame(header,Buffer.from(data??bytes??[]));
  assert.deepEqual(reader.push(wire).map(normalize),[sent]);
  packets.push(wire.toString('hex'));
}
assert.equal(packets.length,40);
const path=new URL('../hashish/internal/chord/testdata/pi-tui-channel.json',import.meta.url);
const content=JSON.stringify({revision,cases,packets},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Terminal channel fixture differs from pinned Pi');
console.log('Chord terminal channel:',cases.length,'traces,',steps.length,'events,',obs.length,'observations,',packets.length,'wire frames',mode);
