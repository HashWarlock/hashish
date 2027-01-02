// Pi terminal tools, output and page decisions. The SQLite trace is
// generated separately with test/integration/pi-terminal-store.mjs.
// No daemon, host keys, user files or network are involved here.
import assert from 'node:assert/strict';
import {readFileSync, writeFileSync} from 'node:fs';
import {mode,revision,load,blob,source,hex} from './vroom-terminal-reference.mjs';

const clean=name=>source(name).replace(/^import .*;$/gm,'');
const wait=source('tool-wait');
const shape=source('contract').match(/const TerminalId = str<TerminalId>\(\{ min: 1, max: (\d+), pattern: "([^"]+)"/);
assert.ok(shape);
const {plainText,readText,captureText,listText,closeText,terminalRoute,toolWait,unseenOf,noteLooked,
  typedChange,socketUrl}=await load([
  clean('plain-text'),clean('tool-text'),clean('unseen'),clean('typed-change'),
  'const invalid=(_field,why)=>new Error(why);',
  wait.slice(wait.indexOf('export function toolWait(')),
  'const TerminalId=new RegExp('+JSON.stringify(shape[2])+');',
  'const checkValue=(re,s)=>s.length<='+shape[1]+'&&re.test(s)?undefined:"invalid";',
  clean('terminal-route'),
  source('attach-socket').match(/export function socketUrl\([\s\S]+?\n}/)[0],
].join('\n'));
const evidence=[
  "attach-refusal.test.tsx",
  "attach-socket.test.ts",
  "attach.test.ts",
  "call-line.test.ts",
  "color-levels.test.ts",
  "color-space.test.ts",
  "ghostty.test.ts",
  "host.test.ts",
  "kept-terminals.test.ts",
  "keyboard-input.test.ts",
  "list-width.test.tsx",
  "machine-terminals-part.stand-ins.test.tsx",
  "machine-terminals-part.test.ts",
  "machine-terminals.test.ts",
  "messages.test.ts",
  "output-pump.test.ts",
  "output-ring.test.ts",
  "pane-controls.test.tsx",
  "pane-screens.test.tsx",
  "pane-watching.test.ts",
  "pane.test.ts",
  "plain-text.test.ts",
  "screen.test.tsx",
  "server.test.ts",
  "side-commands.test.tsx",
  "store.test.ts",
  "terminal-keys.test.ts",
  "terminal-palette.test.ts",
  "terminal-route.test.ts",
  "terminal-theme.test.ts",
  "terminals-object.test.ts",
  "terminals-pane.test.tsx",
  "tool-cards.stand-ins.test.tsx",
  "tool-text.test.ts",
  "tool-wait.test.ts",
  "tools-object.test.ts",
  "tools.test.ts",
  "typed-change.test.ts",
  "unseen.test.ts",
  "viewer.test.ts",
  "worker.test.ts"
];
const suites=evidence.map(name=>{
  const file='test/'+name;
  const lines=blob(file).toString('utf8').split('\n');
  let groups=[''];
  const cases=[];
  for(const [i,line] of lines.entries()){
    const section=line.match(/^\s*describe\("(.+?)",/);
    if(section)groups=[section[1]];
    if(line.includes('describe(`the contrast on a '))groups=['light','dark'].map(s=>'the contrast on a '+s+' background');
    if(line.includes("describe(`the terminal tools' cards"))groups=['phone','desktop'].map(s=>"the terminal tools' cards on stand-ins ("+s+')');
    const match=line.match(/^\s*it\("(.+?)",/);
    if(!match)continue;
    assert.ok(groups.length,file);
    for(const group of groups)cases.push({line:i+1,group,title:match[1]});
  }
  assert.ok(cases.length,file);
  return {file,cases};
});
assert.equal(suites.length,41);
const texts=[];
function plain(bytes){
  const data=Buffer.from(bytes);
  texts.push({bytes:hex(data),text:plainText(new TextDecoder().decode(data))});
}
for(const s of ['','\x1b[1;31mred\x1b[0m \x1b]0;title\x07ok\x1b]8;;x\x1b\\\x1b(Bdone',
  '\x9b31mc1\x9d0;t\x9c!','10%\r50%\r100%\n','abc\bX\n','long line\rshort\x1b[K\n',
  'a   \n$ ','⏱ 😀\b🎯','a\tb\rx\x1b[1K','abc\x1b[2Kx','ab\x1b[','a\x1b',
  'abc\u00a0\nnext\t','a\x00b\x7fc\x80','\ufefffirst','界😃\n🧭\bX'])plain(s);
for(const introducer of [']','P','X','^','_']){
  for(const start of ['\x1b'+introducer,String.fromCodePoint(introducer.charCodeAt(0)+64)]){
    for(const stop of ['\x1b\\','\x9c','\x07',''])plain('before'+start+'hidden'+stop+'after');
  }
}
for(const mode of ['','0','1','2','3','12']){
  for(const pos of ['','\r','\b','\rX'])plain('abc'+pos+'\x1b['+mode+'K!');
}
for(const a of [[0xe2,0x82],[0xf0,0x9f,0x9a,0x58],[0x80,0x81,0x5a],[0xed,0xa0,0x80],[0xc0,0x80]])plain(a);

const routes=[[],['t-1'],['APP_2'],[''],['a b'],['a','b'],['.'],['a/b'],['a'.repeat(64)],['a'.repeat(65)]]
  .map(parts=>{
    const parsed=terminalRoute.parse(parts);
    if(parsed)assert.deepEqual(terminalRoute.format(parsed.value),parts);
    return {parts,ok:!!parsed,id:parsed?.value??''};
  });
const waits=[];
for(const fallback of ['quiet','none']){
  for(const [w,timeout,pattern,ignore] of [['',10,'',false],['',2.5,'',false],['exit',10,'',false],
    ['none',10,'',false],['quiet',1,'',false],['exit',30,'tick 6',false],['',10,'ready',true],
    ['',10,'(?i)listening on',false],['',10,'tick (6',false],['',10,'(?s)a.b',false],['',10,'(?i)',false]]){
    const input={fallback,wait:w,seconds:timeout,pattern,ignore};
    try {
      const r=toolWait({wait:w||undefined,timeout,match:pattern||undefined,ignoreCase:ignore},
        {until:fallback,timeoutS:10});
      waits.push({...input,ok:true,until:r?.until??'',ms:r?.timeoutMs??0,compiled:r?.pattern??'',fold:r?.ignoreCase??false});
    } catch { waits.push({...input,ok:false,until:'',ms:0,compiled:'',fold:false}); }
  }
}
const reports=[];
for(const [front,unknown,exit] of [['',false,-1],['make',false,-1],['',true,-1],['',false,2]]){
  for(const screen of [false,true]){
    for(const skipped of [0,1200]){
      for(const waited of ['quiet','timeout']){
        const output=screen?'~\n~':'tick 82';
        const base={window:1,running:exit<0,foreground:front||undefined,foregroundUnknown:unknown,
          exitCode:exit<0?undefined:exit};
        const text=readText({...base,output,skipped,screen,waited});
        const capture=captureText({...base,output});
        const listing=listText([{...base,name:'dev',location:{folder:'/w'},opener:'agent'}]);
        reports.push({front,unknown,exit,screen,skipped,waited,output,text,capture,listing});
      }
    }
  }
}
assert.equal(closeText(3),'Closed window 3.');
assert.equal(listText([]),'No terminals.');

const visits=[];
const seen=new Map();
for(const [now,shown,a,b,end] of [
  [0,'a',10,20,-1],[5,'a',11,21,-1],[10,'b',11,21,-1],[11,'b',12,22,-1],
  [2004,'b',13,23,-1],[2005,'b',14,24,-1],[2006,'a',14,24,-1],[5000,'a',20,25,40],
  [6000,'a',22,-2,-1],[6001,'a',22,-1,-1],[6002,'a',22,27,-1],[6003,'a',22,28,-1]]){
  const rows=[{terminal:'a',run:{kind:'running'}}];
  if(b!==-2)rows.push({terminal:'b',run:end<0?{kind:'running'}:{kind:'ended',at:end}});
  const screens=[{terminal:'a',outputAt:a}];
  if(b>=0)screens.push({terminal:'b',outputAt:b});
  const unseen=[...unseenOf(rows,screens,shown,seen,now)];
  noteLooked(seen,rows,screens,shown,now);
  visits.push({now,shown,a,b,end,unseen,count:seen.size});
}
// pane.test.ts opens three terminals while jobs on the first two run.
// Replay both orders without tying the five-second delay to host speed.
const activity=[];
for(const sequence of [
  [[0,'a',10,-2,-2,-1],[100,'b',10,20,-2,-1],[300,'c',10,20,30,-1],
    [5000,'c',11,20,30,-1],[5100,'c',11,20,30,24],[5200,'a',11,20,30,24],[5300,'b',11,20,30,24]],
  [[0,'a',10,-2,-2,-1],[5000,'a',11,-2,-2,-1],[7000,'b',11,20,-2,-1],
    [12000,'b',11,20,-2,24],[14000,'c',11,20,30,24],[14100,'a',11,20,30,24],[14200,'b',11,20,30,24]],
]){
  const looked=new Map();
  for(const [now,shown,a,b,c,end] of sequence){
    const screens=[{terminal:'a',outputAt:a}];
    if(b>=0)screens.push({terminal:'b',outputAt:b});
    if(c>=0)screens.push({terminal:'c',outputAt:c});
    const rows=screens.map(({terminal})=>({terminal,
      run:terminal==='b'&&end>=0?{kind:'ended',at:end}:{kind:'running'}}));
    const unseen=[...unseenOf(rows,screens,shown,looked,now)];
    noteLooked(looked,rows,screens,shown,now);
    activity.push({now,shown,a,b,c,end,unseen,count:looked.size});
  }
}
assert.deepEqual(activity.map(v=>v.unseen),[
  [],[],[],['a'],['a','b'],['b'],[], [],[],[],[],[],[],[],
]);
const edits=[['ls','ls -la'],['teh','the '],['abcdef','ab'],['🎯a','a'],['','x\n'],['a','a']].map(([before,after])=>{
  const {deleted,inserted}=typedChange(before,after);
  return {before,after,bytes:hex(Buffer.from('\x7f'.repeat(deleted)+inserted))};
});
const addresses=[];
for(const secure of [false,true]){
  for(const address of ['/x/pi.terminals/attach/s1/t1','http://other.example/path','https://other.example/path','wss://other.example/path']){
    addresses.push({secure,address,url:socketUrl(address,{protocol:secure?'https:':'http:',host:'pi.example:8443'})});
  }
}
const list=source('list-width');
const controls=source('pane-controls');
const pane=blob('terminals-pane.tsx').toString('utf8');
const sockets=source('attach-socket');
const protocol=source('socket-protocol');
const part=(s,start,end)=>{
  const a=s.indexOf(start),b=s.indexOf(end,a+start.length);
  assert.ok(a>=0&&b>a,start);
  return s.slice(a,b);
};
const ui=await load([
  part(pane,'function shownOf(','\n}')+'\n}',
  'const getComputedStyle=element=>({minInlineSize:element.min});',
  list.slice(list.indexOf('const UNMEASURED')),
  controls.slice(controls.indexOf('export function accessTo(')),
  protocol.split('\n').filter(s=>s.startsWith('export const CLOSE_')).join('\n'),
  part(sockets,'const FINAL_CLOSES','/** What an attempt'),
  'export {rangeOf,shownOf,FINAL_CLOSES,FINAL_REFUSALS};'
].join('\n'));
const ranges=[];
for(const [measured,whole,min] of [[0,0,0],[210,900,140],[100,200,180],[88,375,-1],[16,128,15],[0,600,0]]){
  const el={min:min<0?'auto':min+'px',getBoundingClientRect:()=>({width:measured})};
  const range=ui.rangeOf(el,{getBoundingClientRect:()=>({width:whole})});
  ranges.push({measured,whole,least:min,now:range.now,min:range.min,max:range.max});
}
const choices=[];
for(let mask=0;mask<8;mask++){
  const rows=['a','b','c'].map((terminal,i)=>({terminal,run:{kind:(mask&(1<<i))?'ended':'running'}}));
  choices.push({mask,id:ui.shownOf(rows).terminal});
}
const retries=[];
for(const code of [0,1006,1012,4000,4403,4404,4409]){
  for(const refusal of ['','forbidden','gone','invalid','unavailable']){
    retries.push({code,refusal,retry:!ui.FINAL_CLOSES.has(code)&&!ui.FINAL_REFUSALS.has(refusal)});
  }
}
const machines=[];
for(const own of ['','a','b']){
  for(const access of ['none','read','use']){
    const controls={where:own?{kind:'somewhere',location:{machine:own}}:{kind:'nowhere'},
      machines:[{machine:'a',access},{machine:'b',access:'use'},{machine:'c',access:'read'}]};
    machines.push({own,access,here:ui.opensHere(controls),others:ui.otherMachines(controls).map(r=>r.machine)});
  }
}
const result={revision,suites,ranges,choices,retries,machines,texts,routes,waits,reports,visits,activity,edits,addresses};
const file=new URL('../hashish/internal/roomterminal/testdata/pi-tool-calls.json',import.meta.url);
const json=JSON.stringify(result,null,2)+'\n';
if(mode==='--write')writeFileSync(file,json);
else assert.equal(readFileSync(file,'utf8'),json);
console.log('PASS Pi terminal comparisons',Object.fromEntries(Object.entries(result)
  .filter(([k,v])=>k!=='suites'&&Array.isArray(v)).map(([k,v])=>[k,v.length])));
