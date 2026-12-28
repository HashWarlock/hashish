// Exercise Roam's running terminal, viewer, output ring and access watch
// together. A record-only machine, parser and socket replace system I/O.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {mode,revision,source,load,hex} from './vroom-terminal-reference.mjs';

const part=(file,from,to)=>{
  const text=source(file),start=text.indexOf(from),end=to?text.indexOf(to,start):text.length;
  assert.ok(start>=0 && end>start,file);
  return text.slice(start,end);
};
const constants=source('socket-protocol').match(/^export const (?:OUTPUT_WINDOW|PING_MS|CLOSE_\w+) = .*;$/gm);
assert.ok(constants?.length>=5);
const {OutputRing,RunningTerminal,Viewer,followAccess}=await load([
  ...constants,
  'const NO_TIME=0,epochNow=()=>1,terminalPalette=page=>page;',
  'const ViewerMessage={},checkValue=()=>undefined;',
  'const setTimeout=()=>1,clearTimeout=()=>{};',
  'const setInterval=setTimeout,clearInterval=clearTimeout;',
  source('output-ring'),
  part('running','const DEFAULT_PAGE'),
  part('viewer','const MAX_BACKLOG'),
  part('attach','export function followAccess','/** `Machines` of'),
  part('attach','function accessOf','/** Whether `value`')
].join('\n'));
const chunk=text=>Buffer.from(text);
const rings=[];
for(const capacity of [1,4,8,31]){
  const ring=new OutputRing(capacity);
  for (const value of ['abcdef','ghij',25,'λxy',1,'ABCDEFGHIJKLMNOP',39,'','?', '🔎']){
    if(typeof value==='number')ring.skipTo(value);
    else ring.append(chunk(value));
    for(const cursor of [0,3,ring.start,ring.end,ring.end+7]){
      const {bytes,skipped}=ring.since(cursor);
      rings.push({capacity,action:String(value),jump:typeof value==='number',cursor,
        start:ring.start,next:ring.end,skipped,data:hex(bytes)});
    }
  }
}

async function session(actions){
  let writes=[],resizes=[],viewers=[],run={kind:'running'};
  const remote={
    write:bytes=>writes.push(hex(bytes)),
    resize:(x,y)=>resizes.push([x,y])
  };
  // A '?' represents one terminal query. Replays should draw it silently.
  const parser={terminal({cols,rows,onReply}){
    let screen=Buffer.alloc(0);
    return {
      cols,rows,free(){},title(){return ''},
      resize(x,y){this.cols=x;this.rows=y},
      snapshot(){return screen.slice()},
      write(data){
        screen=Buffer.concat([screen,data]);
        if(data.includes(63))onReply(chunk('reply'));
      }
    };
  }};
  const machine=new RunningTerminal({run},{cols:80,rows:24},parser,{screenChanged(){}});
  function watch(access){
    let receive,listener,finish,once;
    const frames=[];
    const socket={readyState:1,OPEN:1,bufferedAmount:0,
      on(name,cb){assert.equal(name,'message');receive=cb},
      once(name,cb){assert.equal(name,'close');once=cb},
      close(code){if(this.readyState!==1)return;this.readyState=3;frames.push('closed/'+code);once()},
      send(data){
        if(typeof data!=='string'){frames.push(hex(data));return}
        const m=JSON.parse(data);
        if(m.type==='snapshot'||m.type==='size')frames.push(m.type+'/'+m.cols+'/'+m.rows);
        if(m.type==='driving')frames.push('drive/'+(m.drive??0));
        if(m.type==='ended')frames.push('end/'+(m.exitCode??'unknown'));
      }
    };
    const lost=new AbortController();
    lost.signal.addEventListener('abort',()=>socket.close(4403));
    const w={start(cb){listener=cb}, closed:new Promise(resolve=>{finish=resolve})};
    followAccess(w,'local',access,socket,lost);
    new Viewer(socket,machine,access).start();
    viewers.push({socket,frames,receive,listener,finish});
  }
  const steps=[];
  for(const [op,who=0,message='',at=0,width=0,height=0] of actions){
    const v=viewers[who];
    switch(op){
      case 'connect':machine.attached(remote,{kind:message,from:at,liveFrom:who,cols:width,rows:height});break;
      case 'watch':watch(message);break;
      case 'write':v.receive(chunk(message),true);break;
      case 'resize':machine.resizeFor(at,width,height);break;
      case 'out':machine.output(chunk(message),at);break;
      case 'detach':machine.detached();break;
      case 'leave':v.socket.close(1000);break;
      case 'grant':await v.listener({kind:'value',value:{rows:[{machine:'local',access:message}]}});break;
      case 'failed':await v.listener({kind:'failed'});break;
      case 'watchEnd':v.finish({kind:message});await Promise.resolve();break;
      case 'end':run={kind:'ended',exitCode:message==='unknown'?null:at};machine.end(run.exitCode,{run});break;
      case 'gone':machine.close();break;
      case 'restart':machine.release();break;
      default:throw Error(op);
    }
    const last=machine.ring.since(0);
    steps.push({op,who,message,at,width,height,writes:writes.splice(0),resizes:resizes.splice(0),
      events:viewers.map(x=>x.frames.splice(0)),next:machine.next,data:hex(last.bytes),skipped:last.skipped});
  }
  machine.release();
  return steps;
}
const start=['connect',0,'fresh',0,80,24],use=['watch',0,'use'],read=['watch',0,'read'];
const sessions=[
  await session([start,use,['out',0,'run?',0],['write',0,'y'],['out',0,'n?ning',2],['out',0,'run?',0],
    ['leave'],['out',0,'!',8],use,['detach'],['write',1,'queued'],['resize',1,'',2,120,40],
    ['connect',12,'continued',9,80,24],['out',0,'g!a??b?',7],['end',0,'',7],read]),
  await session([start,use,read,use,['write',1,'ignored'],['write',2,'next'],['resize',0,'',1,40,20],
    ['resize',2,'',2,110,27],['leave',2],['leave',1],['resize',0,'',3,77,33],['out',0,'ab'],
    ['detach'],['connect',23,'fresh',20,63,18],['out',0,'x?yz?',20],['out',0,'gap',45],['restart']]),
  await session([start,use,['grant',0,'use'],['grant',0,'read'],read,['grant',1,'none'],use,
    ['failed',2],read,['watchEnd',3,'ended'],use,['watchEnd',4,'stopped'],['gone']]),
  await session([['connect',4,'fresh',0,80,24],['out',0,'old?'],read,['end',0,'unknown'],use])
];
const result={revision,rings,sessions};
const path=new URL('../hashish/internal/roomterminal/testdata/recovery.json',import.meta.url);
const json=JSON.stringify(result,null,2)+'\n';
if(mode==='--write')writeFileSync(path,json);
else assert.equal(readFileSync(path,'utf8'),json);
console.log('Pi retained output',rings.length,'reads,',sessions.length,'sessions,',sessions.flat().length,'steps');
