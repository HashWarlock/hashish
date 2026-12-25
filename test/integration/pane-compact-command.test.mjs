import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import '../../hashish/internal/canvas/session.js';

const {compact,compactFocus}=globalThis.VroomSession;
const fixture=JSON.parse(readFileSync(new URL('./fixtures/pi-compact-command.json',import.meta.url)));

test('V recognizes the pinned Roam /compact command and preserves the focus',()=>{
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  assert.equal(fixture.cases.length,73);
  let matches=0;
  for (const {name,text,focus} of fixture.cases) {
    const command=compact(text);
    assert.deepEqual(command,focus===null?null:{focus},name);
    if (command) matches++;
  }
  assert.equal(matches,44);
  for (const value of [null,undefined,0,{},['/compact']]) {
    assert.equal(compact(value),null);
    assert.equal(compactFocus(value),false);
  }
});

test('V checks the complete slash prefix and all UTF-16 separator units',()=>{
  const word='/compact';
  for (let i=0;i<word.length;i++) {
    const replace=unit=>word.slice(0,i)+String.fromCharCode(unit)+word.slice(i+1);
    for (const unit of [0,32,0xd800,0xffff,word.charCodeAt(i)+256,word.charCodeAt(i)+32768])
      assert.equal(compact(replace(unit)+' note'),null);
    assert.equal(compact(word.slice(0,i)),null);
  }
  for (let unit=0;unit<=0xffff;unit++) {
    const separator=String.fromCharCode(unit);
    const command=compact(word+separator+'Note');
    if (/\s/u.test(separator)) assert.deepEqual(command,{focus:'Note'});
    else assert.equal(command,null,'Unexpected separator U+'+unit.toString(16));
  }
});

test('V keeps unsafe commands distinct from ordinary sends and rejects their focus',()=>{
  for (const unit of [...Array.from({length:32},(_,i)=>i),127,133,0x2028,0x2029,
      0xd800,0xdbff,0xdc00,0xdfff]) {
    const focus='a'+String.fromCharCode(unit)+'b';
    const command=compact('/compact '+focus);
    assert.deepEqual(command,{focus});
    assert.equal(compactFocus(command.focus),false);
  }
  for (const text of ['  ','\ufeffnote','note\n','\ttrim me']) {
    assert.equal(compactFocus(text),false);
    assert.equal(compactFocus(compact('/compact '+text).focus),true);
  }
  assert.equal(compactFocus(''),true);
  assert.equal(compactFocus('a\u00a0b · Cafe\u0301 · 東京 · 📚 · \ufffd'),true);
});

test('V enforces 256 UTF-8 bytes at every scalar width without replacing malformed input',()=>{
  for (const point of [0x7e,0x80,0x7ff,0x800,0xd7ff,0xe000,0xffff,0x10000,0x10ffff]) {
    const last=String.fromCodePoint(point);
    const fit='x'.repeat(256-Buffer.byteLength(last))+last;
    assert.equal(compactFocus(fit),true);
    assert.equal(compactFocus('x'+fit),false);
  }
  for (const focus of ['a'.repeat(257),'📚'.repeat(64)+'a','\ud800','\udc00']) {
    assert.deepEqual(compact('/compact '+focus),{focus});
    assert.equal(compactFocus(focus),false);
  }
  assert.equal(compactFocus('📚'.repeat(64)),true);
});
