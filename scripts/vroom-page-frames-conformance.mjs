// Compare both pinned page recorders on synthetic outbound Chord traffic.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function block(text,from,to) {
  const first=text.indexOf(from),last=to ? text.indexOf(to,first+1) : text.length;
  assert.ok(first>=0 && last>first,from);
  return text.slice(first,last);
}
function load(text,entry,bindings) {
  const code=stripTypeScriptTypes(text.replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+code+'\nreturn '+entry+';')(...Object.values(bindings));
}

const api=path=>source('apps/roam/src/api/v1/testing/'+path+'.ts');

const {frameOf,RECORD_FRAMES}=load(block(api('frames'),'const RECORD_FRAMES ='),'{frameOf,RECORD_FRAMES}',{});
const recordedLink=load(block(api('page/frames'),'export function recordedLink'),'recordedLink',{frameOf});
const chord=JSON.parse(readFileSync(new URL('../hashish/internal/chord/testdata/pi-link.json',import.meta.url)));
assert.equal(chord.revision,revision);
assert.equal(chord.frames.length,85);
const data=chord.frames.map(row=>Buffer.from(row.binary,'hex'));
const frames=data.map(bytes=>frameOf(bytes));
const traces=[];
function trace(steps) {
  const chrome=[],native=[];
  const window={};
  class WebSocket {
    send(raw) { chrome.push(Buffer.from(raw).toString('hex')); }
  }
  // The upstream installer sees only this in-memory socket and window.
  Function('window','WebSocket',RECORD_FRAMES)(window,WebSocket);
  const socket=new WebSocket();
  const rec=recordedLink({send:raw=>native.push(Buffer.from(raw).toString('hex'))});
  const snapshots=[];
  for(const step of steps){
    if(typeof step==='number'){
      socket.send(data[step]);
      rec.link.send(data[step]);
    } else if(typeof step==='string'){
      window.gate.match=step;
      rec.frames.gate(step);
    } else {
      window.releaseGate(step.count);
      rec.frames.release(step.count);
    }
    const sent=rec.frames.sent(),held=rec.frames.held();
    assert.deepEqual(native,chrome);
    assert.deepEqual(sent,window.sentFrames.map(b=>frameOf(new Uint8Array(b))));
    assert.deepEqual(held,window.gate.held.map(([, ,b])=>frameOf(new Uint8Array(b))));
    const holds=rec.frames.holds();
    assert.deepEqual(holds,sent.filter(f=>f.kind==='hold'));
    const index=raw=>chord.frames.findIndex(f=>f.binary===raw);
    snapshots.push({
      action:typeof step==='number'?'send':typeof step==='string'?'gate':step.count===undefined?'all':'partial',
      text:typeof step==='string'?step:'',
      value:typeof step==='number'?step:(step.count??0),
      sent:native.map(index),
      held:window.gate.held.map(([, ,b])=>index(Buffer.from(b).toString('hex'))),
      holds:holds.length
    });
  }
  traces.push(snapshots);
}
trace([0,'app.notes',11,2,9,12,{count:1},3,{count:1},{},2]);
trace(['',2,3,11,{count:0},9,{count:-1},12,{count:20},3]);
trace(['missing',12,2,11,{},9]);
trace(['',{},11,2,'app.notes',12,3,'missing',11,{},4]);
trace(['"session"',2,3,9,11,{count:2},13,{count:2},12]);
trace(['app.notes',2,3,9,12,{count:1},11,{count:1},2,{},11]);
const fixture=new URL('../hashish/testing/testdata/pi-page-frames.json',import.meta.url);
const content=JSON.stringify({revision,frames,traces},null,2)+'\n';
if(mode==='--write') writeFileSync(fixture,content);
else assert.equal(readFileSync(fixture,'utf8'),content);
console.log('Vroom recorder',frames.length,'frames,',traces.length,'sequences,',traces.flat().length,'snapshots');
