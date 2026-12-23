// Node 24. Replay pinned actions and launcher decisions in memory. No
// launch, clipboard, platform opener, filesystem lookup or real terminal.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { posix, win32 } from 'node:path';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-tui-prompt-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root = revision + ':packages/chord';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
const source = file => stripTypeScriptTypes(git('cat-file','blob',root + '/src/node/tui/'+file+'.ts'),
  {mode:'strip'}).replace(/^import .*;$/gm,'');
const actions = source('actions');
const launcher = source('launcher');
assert.equal(launcher.split('class Launcher {').length,2);
// Add accessors to feed synthetic input and frames to the original class.
// The original startup routines are never called. Fake time and a fake
// process keep interrupts and terminal teardown independent of the runner.
const controls = `
  testPort(post) {
    this.#sandbox = {post,terminate() {}};
    return {
      ask: (run) => this.#confirm(() => run(this.#prompter())),
      input: this.#onInput, resize: this.#onResize,
      write: (text) => this.#write(text),
      stop: () => this.finish(0),
      finished: () => this.#finished,
      reset: RESET_MODES,
    };
  }`;
const pinned = [
  'let time = 0; export function tick(now) { time=now }',
  'const Date={now:()=>time},process={off(){},platform:"test"};',
  source('filter'), actions, launcher.replace('class Launcher {','class Launcher {'+controls),
  'export {Launcher,attachable,fileLines,MAX_HELD,PROMPT_GUARD_MS};',
].join('\n');
assert.doesNotMatch(pinned,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi = await import('data:text/javascript;base64,'+Buffer.from(pinned).toString('base64'));
assert.deepEqual([pi.MAX_HELD,pi.PROMPT_GUARD_MS,pi.MAX_ATTACHMENT],[1<<20,300,16<<20]);
const hex = str => Buffer.from(str).toString('hex');
const decode = text => Buffer.from(text,'hex').toString();
const platform = windows => windows ? 'win32' : 'linux';
async function question(request,text,columns,windows=false) {
  if (request==='attach') {
    if (!pi.attachable(text,platform(windows))) return [];
    return pi.fileLines(text,windows ? win32 : posix,'Attach this file? [y/N]');
  }
  let lines;
  // Always decline here. Replay the captured question separately below.
  const terminal={columns,ask:async value=>{lines=value;return false}};
  try {
    await pi.act({kind:request,text,url:text},terminal);
  } catch(error) {
    assert.match(error.message,/^copy: |^open: /);
    return [];
  }
  assert.ok(lines.length);
  return lines;
}

const questions = [], paths = [], wrapping = [], traces = [];
async function sample(request,text,columns=80,windows=false) {
  const lines=await question(request,text,columns,windows);
  questions.push({request,text:hex(text),columns,windows,lines:lines.map(hex)});
}
for (const columns of [12,13,19,24,80,120]) {
  for (const text of ['', 'a\tb', '中😀\u0301', '\n\n\n\n\n\n', 'a\nb\nc\nd\ne\nf\n😀',
    '😀'.repeat(81),'αβγ'.repeat(31)+'\n\n', 'z'.repeat((columns-4)*5)+' end',
    '  hello\u200b\u200d ', 'a'.repeat(7 * (columns-4))]) await sample('copy',text,columns);
  const lines=['','a\x1b]52;c;x\x07b\u200b\u202e', 'b'.repeat(40), '日本語の文字', '📌😃\u0301a'];
  wrapping.push({columns,lines:lines.map(hex),rows:pi.promptLines(lines,columns).map(hex)});
}
for (const [lo,hi] of [[0,31],[127,159],[0x202a,0x202e],[0x2066,0x2069]]) {
  for(let code=lo;code<=hi;code++) await sample('copy','a'+String.fromCodePoint(code)+'b');
}
for (const text of ['https://example.test','https://a.example/?x=1&more',
  'http://localhost:8080/path#a','https://beta-1.example:12345/logs?id=3',
  'https://user@example.test/x','http://a:b@example.test/', 'file:///photo.png',
  'javascript:void(0)','ftp://example.test','https://x:99999/','data:text/plain,hello','']) {
  await sample('open',text);
}
for(const windows of [false,true]) {
  for (const path of ['notes/sprint.md','docs/road map.md','東京/➕.md','bad  path',' leading',
    'trailing ','a\u2028x','a\u2029x','bad\u200b','bad\u00a0','bad\u202e','x\ty','x\ny','x\0y',
    '\\\\server\\share','//host/docs','\\\\?\\device','a/con','a/com0.txt','prn',
    'LPT9.A','lpt10','NUL.txt','CONIN$','CONOUT$.txt','c:\\aux','conifer','x.aux']) {
    paths.push({text:hex(path),windows,allowed:pi.attachable(path,platform(windows))});
  }
  for (const file of (windows ? ['C:\\notes.txt','D:\\Work\\Release notes.md'] :
    ['/notes.txt','/vroom/Release notes.md','/vroom/文書.md'])) await sample('attach',file,80,windows);
}

const ask=(time=0,text='hello',request='copy')=>({kind:'request',at_ms:time,request,text:hex(text)});
const input=(at_ms,data)=>({kind:'input',at_ms,text:hex(data)});
const frame=(at_ms,data,count=1)=>({kind:'frame',at_ms,text:hex(data),count});
const resize=(at_ms,columns,rows)=>({kind:'resize',at_ms,columns,rows});
const done=(at_ms,ticket=1)=>({kind:'done',at_ms,ticket});

async function replay(name,events) {
  let actions=[],id=0,complete,exitCode=0;
  const steps=[];
  const emit=(kind,fields={})=>actions.push({kind,...fields});
  const output={columns:80,rows:24,off(){},write(text){
    if(text===port.reset) emit('exit',{text:hex(text),code:exitCode});
    else if(text.startsWith('\x1b[?2026l\x1b[s'))emit('draw',{text:hex(text),ticket:id});
    else if(text.endsWith('\x1b[u'))emit('clear',{text:hex(text),ticket:id});
    else if(text)emit('write',{text:hex(text)});
  }};
  const owner=new pi.Launcher(new URL('https://invalid.example'),'synthetic',{input:{off(){}},output});
  const port=owner.testPort(message=>{
    if (port.finished()) return;
    if (message.kind==='input')emit('input',{text:hex(message.data)});
    else if(message.kind==='resize')emit('resize',{columns:message.columns,rows:message.rows});
    else throw Error('Unexpected launcher message');
  });
  for (const event of events) {
    const {kind,at_ms,columns,rows,text='',request,count=1}=event;
    assert.ok(at_ms >= (steps.at(-1)?.event.at_ms ?? 0));
    pi.tick(at_ms);
    actions=[];
    if (kind==='request') {
      const lines=await question(request,decode(text),output.columns||80);
      assert.ok(lines.length);
      port.ask(async terminal=>{
        id++;
        let yes;
        try { yes=await terminal.ask(lines) }
        catch(error) {
          assert.match(error.message,/prompt does not fit/);
          emit('refused',{ticket:id});
          return;
        }
        if(port.finished())return;
        emit(yes?'yes':'no',{ticket:id});
        if(yes) await new Promise(resolve=>{complete=resolve});
      }).catch(error=>{
        assert.match(error.message,/prompt is open/);
        emit('refused');
      });
    } else if(kind==='resize') {
      output.columns=columns;
      output.rows=rows;
      port.resize();
    } else if(kind==='frame') {
      port.write(decode(text).repeat(count));
    } else if(kind==='input') {
      exitCode=130;
      port.input(decode(text));
    } else if(kind==='done') {
      assert.equal(event.ticket,id);
      complete(); complete=undefined;
    } else {
      assert.equal(kind,'stop');
      exitCode=0;
      await port.stop();
    }
    // Drain promise callbacks for the prompt and its finally block.
    await new Promise(resolve=>setImmediate(resolve));
    steps.push({event,actions});
  }
  traces.push({name,steps});
}
for(const [index,key] of ['y','Y','n','N','yes',' y','y\n','\r','\x1b','💛',''].entries()) {
  await replay('key '+index,[ask(10),frame(11,'w'),input(309,'y'),input(310,key),
    ...(['y','Y'].includes(key)?[done(311)]:[])]);
}
await replay('one at a time',[ask(),ask(1),frame(2,'A'),input(300,'Y'),ask(301),frame(302,'B'),
  input(303,'x'),done(304),ask(305),input(605,'n')]);
await replay('reflow',[resize(0,0,0),ask(1,'想法'.repeat(22)+'\n👁'),resize(102,23,36),
  resize(201,50,18),input(301,'n'),resize(302,100,32)]);
await replay('URL',[ask(5,'https://a.example/?x=1&more','open'),input(304,'n'),input(305,'y'),done(310)]);
await replay('file',[ask(20,'/docs/議事録.md','attach'),input(320,'n')]);
await replay('too short',[resize(0,80,2),ask(),resize(1,80,3),ask(2),input(302,'y'),done(303,2)]);
await replay('filtered flush',[frame(0,'init'),ask(1),frame(2,'A\x1b]0;title\x07B'),
  frame(3,'x',65537),frame(4,'\x1b[31mred\x1b[0m'),frame(5,'\x1b]52;c;hidden'),
  frame(6,'left'),input(301,'n'),frame(302,'end')]);
await replay('held units',[ask(),frame(1,'😀',524286),frame(2,'12345'),frame(3,'A'),
  frame(4,'B😀'),frame(5,'C'),input(300,'y'),done(305),frame(306,'after')]);
await replay('guard interrupt',[ask(),input(1,'\x03')]);
await replay('third interrupt',[input(0,'\x03'),input(900,'\x03'),input(999,'\x03')]);
await replay('expired first',[input(0,'\x03'),input(1,'\x03'),input(1000,'\x03'),input(1000,'\x03')]);
await replay('coalesced interrupt',[input(1,'a\x03\x03\x03')]);
await replay('shutdown',[ask(),frame(1,'pending'),{kind:'stop',at_ms:4}]);

const rows=table=>'[\n    '+table.map(row=>JSON.stringify(row)).join(',\n    ')+'\n  ]';
const content='{\n  "revision": "'+revision+'",\n  "questions": '+rows(questions)+
  ',\n  "paths": '+rows(paths)+',\n  "wrapping": '+rows(wrapping)+',\n  "traces": '+rows(traces)+'\n}\n';
assert.ok(/^[\x20-\x7e\n]+$/.test(content));
const path=new URL('../hashish/internal/chord/testdata/pi-tui-prompt.json',import.meta.url);
if(mode==='--write')writeFileSync(path,content);
else assert.ok(readFileSync(path,'utf8')===content,'Chord prompt outputs changed');
const steps=traces.flatMap(trace=>trace.steps);
console.log('Chord terminal prompts:',questions.length,'questions,',paths.length,'paths,',
  wrapping.length,'wraps,',traces.length,'traces,',steps.length,'events,',
  steps.flatMap(step=>step.actions).length,'effects',mode);
