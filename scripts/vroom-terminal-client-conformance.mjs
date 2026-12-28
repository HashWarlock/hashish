// Run the pinned Launcher startup and finish paths with a local fixture.
// The fake download yields inert labels. No user script or network runs.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {readFileSync,writeFileSync} from 'node:fs';
import {mode,revision,load,hex,tui} from './vroom-terminal-reference.mjs';

const {Launcher,wire,clock}=await load([
  'const process={env:{},once(){},off(){},on(){},platform:"test"};',
  'let now=0; export function clock(t){now=t}; const Date={now:()=>now};',
  'const MAX_BUNDLE=8<<20; export const wire={};',
  'const Sandbox={start:async (src,settings,receive)=>wire.open(src,settings,receive)};',
  'const fetch=(url,options)=>wire.download(url,options);',
  tui('filter'),tui('actions'),tui('launcher'),
  'export {Launcher};'
].join('\n'));
const text=s=>hex(Buffer.from(s));
async function sample(events){
  const modes=[],writes=[],posts=[],downloads=[];
  let receive,closed=0;
  const input=Object.assign(new EventEmitter(),{isTTY:true,setRawMode:active=>modes.push(active)});
  const output=Object.assign(new EventEmitter(),{columns:0,rows:0,write:s=>writes.push(text(s))});
  wire.download=(url,opts)=>{
    assert.equal(url.origin,'https://fixture.invalid');
    assert.equal(opts.headers.authorization,'Bearer sample');
    downloads.push(url.pathname);
    const start={base:'sample',script:'/_chord/tui/app',combined:'/_chord/tui/local'};
    return new Response(url.pathname.endsWith('start')?JSON.stringify(start):'inert');
  };
  wire.open=(src,settings,callback)=>{
    assert.equal(src,'inert');assert.equal(settings.combined,'inert');
    posts.push('resize/'+settings.columns+'/'+settings.rows);
    receive=callback;
    return {post(m){
      posts.push(m.kind==='input'?'input/'+text(m.data):'resize/'+m.columns+'/'+m.rows);
    },terminate(){closed++}};
  };
  const client=new Launcher(new URL('https://fixture.invalid'),'sample',{input,output,locales:['en']});
  clock(0);
  await client.start();
  assert.equal(downloads.length,3);
  for(const [kind,data='',x=0,y=0] of events){
    if(kind==='input'){clock(x);input.emit('data',Buffer.from(data))}
    else if(kind==='resize'){output.columns=x;output.rows=y;output.emit('resize')}
    else if(kind==='write')receive({kind,data});
    else if(kind==='exit')receive({kind,code:x});
    else if(kind==='stop')await client.finish(0);
    else throw Error(kind);
  }
  const code=await client.exited;
  await client.finish(0);
  assert.equal(input.listenerCount('data'),0);
  assert.equal(output.listenerCount('resize'),0);
  assert.equal(closed,1);
  assert.deepEqual(modes,[true,false]);
  return {events:events.map(([kind,data='',x=0,y=0])=>({kind,data:text(data),x,y})),code,posts,writes,modes};
}
const ctrl=t=>['input','\x03',t];
const traces=[
  await sample([['resize','',108,30],['input','bill😀'],['write','\x1b[32mReady\x1b[0m\r\n'],
    ['write','A\x1b]52;c;eA==\x07B'],['resize','',0,44],['exit','',7]]),
  await sample([ctrl(20),ctrl(220),ctrl(1020),ctrl(1219)]),
  await sample([['write','\x1b[?25lWorking'],['input','\r'],['resize','',96,0],['stop']])
];
const path=new URL('../hashish/internal/roomterminal/testdata/client.json',import.meta.url);
const json=JSON.stringify({revision,traces},null,2)+'\n';
if(mode==='--write')writeFileSync(path,json);
else assert.equal(readFileSync(path,'utf8'),json);
console.log('Pi launcher',traces.length,'sessions,',traces.reduce((n,s)=>n+s.events.length,0),'events');
