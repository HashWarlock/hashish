import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {runInNewContext} from 'node:vm';

const canvas = name => readFileSync(new URL('../../hashish/internal/canvas/' + name, import.meta.url), 'utf8');
const engine = runInNewContext(canvas('tiling.js') + '\n;globalThis.VroomPanes', {atob});
const handler = runInNewContext(canvas('dashboard.js') + '\n;window.VroomDashboard.prototype.key',
  {window:{}, VroomPanes:engine});
const keys = ['F13','ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Escape','Enter','/','?','a','r','t','h','v','z','b'];
const targets = ['button','tile','divider','textarea','chat'];

// Numeric actions for the previous dashboard.js key handler at d52ca43.
// Its Escape path in the chat editor restores focus without cancelling the event.
function previous(key, target, e, chatOpen, zoomed) {
  if (e.defaultPrevented || e.isComposing || e.keyCode === 229) return 0;
  if (key === 'Escape' && chatOpen) return 2;
  if (target === 'chat' || target === 'textarea') return key === 'Escape' && target === 'chat' ? 3 : 0;
  const command = e.ctrlKey || e.metaKey;
  if (target === 'divider' && !command) return 0;
  if (e.altKey && !command && key === 'v') return e.repeat ? 1 : 4;
  const arrow = key.startsWith('Arrow'), tile = target === 'tile';
  if (command || e.altKey) {
    if (tile && e.ctrlKey && e.altKey && arrow) return e.shiftKey ? 9 : 8;
    return command && key === 'z' && !e.shiftKey ? 5 : 0;
  }
  if (arrow) return e.shiftKey ? 7 : 6;
  if (key === 'Escape' && zoomed) return 10;
  if (key === 'Enter' && tile) return 11;
  const action = {'/':12,'?':13,a:14,r:15,t:16}[key] || (tile && {h:17,v:18,z:10,b:19}[key]);
  return action ? (e.repeat ? 1 : action) : 0;
}

function combinations(check) {
  for (let bits = 0; bits < 512; bits++) {
    const [ctrlKey,metaKey,shiftKey,altKey,repeat,isComposing,defaultPrevented,chatOpen,zoomed] =
      Array.from({length:9}, (_, i) => Boolean(bits & (1 << i)));
    for (const keyCode of [0,72,229]) {
      const event = {ctrlKey,metaKey,shiftKey,altKey,repeat,isComposing,keyCode,defaultPrevented};
      for (const [target,kind] of targets.entries()) {
        for (const [index,key] of keys.entries()) check(index,key,target,kind,event,chatOpen,zoomed);
      }
    }
  }
}

test('V preserves dashboard shortcuts across targets, modifiers, held keys and input methods', () => {
  assert.deepEqual(Array.from(engine.keys).slice(1), keys.slice(1).map(key => key.toLowerCase()));
  const actions = new Set();
  combinations((index,key,target,kind,e,chatOpen,zoomed) => {
    const expected = previous(key,kind,e,chatOpen,zoomed);
    const actual = engine.pane_key(index,target,e.ctrlKey,e.metaKey,e.shiftKey,e.altKey,e.repeat,
      e.isComposing,e.keyCode,e.defaultPrevented,chatOpen,zoomed);
    if (actual !== expected) assert.equal(actual,expected,JSON.stringify({key,kind,...e,chatOpen,zoomed}));
    actions.add(actual);
  });
  assert.deepEqual([...actions].sort((a,b) => a-b), Array.from({length:20}, (_, i) => i));
});

test('out-of-range key and target numbers cannot trigger dashboard commands', () => {
  for (const key of [-2147483648,-1,0,16,2147483647]) {
    for (let target = 0; target < targets.length; target++) {
      assert.equal(engine.pane_key(key,target,false,false,false,false,false,false,0,false,true,true),0);
    }
  }
  for (const target of [-2147483648,-1,5,2147483647]) {
    for (const index of keys.keys()) {
      assert.equal(engine.pane_key(index,target,false,false,false,false,false,false,0,false,true,true),0);
    }
  }
});

test('dashboard handler preserves event cancellation, focus and ordered effects without a DOM', () => {
  const digest = createHash('sha256'), calls = [];
  const record = name => (...args) => calls.push([name,...args]);
  const controls = targets.map(kind => ({
    classList:{contains:name => name === kind},
    matches:selector => selector.split(',').includes(kind === 'chat' ? 'input' :
      ['tile','divider'].includes(kind) ? '.' + kind : kind),
    focus:record('input.focus'),
  }));
  const ui = {state:{},modal:{open:false},chat:{},input:controls[4]};
  for (const name of ['toggleChat','stopVoice','focus','voice','shiftDivider','undo','step','zoom',
    'inspect','help','library','resize','theme','balance']) ui[name] = record(name);
  const preventDefault = record('preventDefault');
  combinations((index,key,target,kind,e,chatOpen,zoomed) => {
    ui.chat.hidden = !chatOpen;
    ui.zoomed = zoomed;
    const letter = e.shiftKey && key.length === 1 ? key.toUpperCase() : key;
    handler.call(ui,{...e,key:letter,target:controls[target],preventDefault});
    digest.update(JSON.stringify(calls) + '\n');
    calls.length = 0;
  });
  // SHA-256 of the same ordered effects with both canvas scripts from
  // d52ca431b9fd624119af6aeaa22b18bc6b539427. Shallow checkouts work offline.
  assert.equal(digest.digest('hex'),'d17459fc415453ef493738137acd46bb2d5a949d52d8b66971e317cc19ee9592');
  const split = {target:controls[1],key:'h',preventDefault};
  ui.modal.open = true;
  handler.call(ui,split);
  ui.modal.open = false;
  ui.state = null;
  handler.call(ui,split);
  assert.deepEqual(calls,[]);
});
