// Two exact loopback routes. A fixed observer records public data
// attributes in the next document. It cannot run a caller's script.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

export function worldPages() {
  const pin=JSON.parse(readFileSync(new URL('../../hashish/internal/chord/testdata/pi-link.json',import.meta.url)));
  assert.equal(pin.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  const packets=pin.frames.slice(0,9).map(f=>Array.from(Buffer.from(f.binary,'hex')));
  return new Map([
    ['/w/team?probe=settings&w=team',`<!doctype html><meta charset=utf-8><link rel="icon" href="data:,">
<meta name="viewport" content="width=device-width,initial-scale=1">
<h1 id=title>Settings</h1><button id=append>Append</button><output id=pointer></output>
<script>
const link=new WebSocket('ws://'+location.host+'/frames');
link.onopen=()=>{for(const bytes of ${JSON.stringify(packets)})link.send(new Uint8Array(bytes))};
link.onmessage=()=>{
  const done=document.createElement('p');
  done.id='frames';done.textContent='Ready';document.body.append(done);link.close();
};
const row=document.createElement('span');document.body.append(row);
for (const v of ['a','b','c','c']) row.dataset.probeValue=v;
const append=document.getElementById('append');
append.onpointerdown=event=>{
  if(event.isTrusted)document.getElementById('pointer').textContent=event.pointerType;
};
append.onclick=()=>{
  const box=document.createElement('div');
  box.innerHTML='<i data-probe-value="child"></i>';
  box.dataset.probeValue='hidden';document.body.append(box);box.remove();
};
</script>`],
    ['/w/child?probe=list&w=child&q=R%26D+%2B+10%25+%2F+%E6%9D%B1%E4%BA%AC%7E&empty=',
      `<!doctype html><meta charset=utf-8><link rel="icon" href="data:,"><h1 id=title></h1>
<script>document.getElementById('title').textContent=new URLSearchParams(location.search).get('q');</script>`]
  ]);
}

export async function dataObservation(state,action,name){
  assert.match(name,/^data-[a-z0-9-]{1,59}$/);
  if(action==='record_attribute'){
    const names=state.attributes??=new Set();
    if(names.has(name))return '';
    assert.ok(names.size<32);
    names.add(name);
    await state.page.addInitScript(key=>{
      const book=window.__vroomObserved??=Object.create(null);
      const values=book[key]=new Set();
      function sample(node){
        if(node.nodeType!==1)return;
        add(node.getAttribute(key));
        for(const inner of node.querySelectorAll('['+key+']'))add(inner.getAttribute(key));
      }
      function add(value){
        if(value===null || values.size>256)return;
        if(value.length>1024){book[key]=null;return}
        values.add(value);
      }
      new MutationObserver(records=>{
        for(const entry of records){
          if(entry.type==='attributes'){
            add(entry.oldValue);add(entry.target.getAttribute(key));
          }else{
            entry.addedNodes.forEach(sample);
            entry.removedNodes.forEach(sample);
          }
        }
      }).observe(document,{subtree:true,childList:true,attributes:true,attributeOldValue:true,attributeFilter:[key]});
    },name);
    return '';
  }
  assert.equal(action,'attribute_values');
  return state.page.evaluate(key=>{
    const values=window.__vroomObserved?.[key];
    if(values===null||values?.size>256)throw Error('Attribute overflow');
    return JSON.stringify([...(values??[])]);
  },name);
}

// Observe the disposable socket in Playwright. No host connection is
// opened. Only messages of the current document may affect its result.
export async function recordFrames(state,origin) {
  if(state.capture)return;
  state.capture=true;
  state.page.on('framenavigated',frame=>{
    if(frame===state.page.mainFrame())state.sent=[];
  });
  await state.page.routeWebSocket('**/*',ws=>{
    assert.equal(ws.url(),origin.replace('http:','ws:')+'/frames');
    const current=state.sent;
    ws.onMessage(bytes=>{
      if(!current||current!==state.sent)return;
      assert.ok(Buffer.isBuffer(bytes)&&current.length<256&&bytes.length<=8192);
      current.push(bytes.toString('hex'));
      if(current.length===9)ws.send('done');
    });
  });
}
