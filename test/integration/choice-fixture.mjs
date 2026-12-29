// Render only the synthetic controls. The V WebAssembly functions choose
// whether to issue a request and which completed request can affect the row.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';

export function choicePages(message) {
  const bytes=Buffer.from(message.wasm,'base64');
  assert.ok(bytes.length>8 && bytes.length<=1048576);
  assert.equal('sha256:'+createHash('sha256').update(bytes).digest('hex'),message.digest);
  const module=new WebAssembly.Module(bytes);
  assert.deepEqual(WebAssembly.Module.imports(module),[]);
  assert.deepEqual(WebAssembly.Module.exports(module).map(x=>x.name).sort(),
    ['memory','__v_alloc','main','_start','preference_pick','preference_change','preference_answer'].sort());
  const source=new URL('../../hashish/internal/roomplugins/testdata/pi-preference-choice.json',import.meta.url);
  const {traces}=JSON.parse(readFileSync(source,'utf8'));
  return new Map(traces.map(({options,initial,steps},i)=>{
    // Keep the expected outcomes out of the DOM and the page script.
    const actions=steps.map(s=>s.op==='pick'?{pick:s.text}:{answer:s.id,message:s.message});
    const packet=Buffer.from(JSON.stringify({options,initial,actions})).toString('base64');
    return ['/w/choice/'+i,`<!doctype html><meta name=viewport content="width=device-width,initial-scale=1">
      <title>Preference review</title>
      <h1>Personal preference</h1>
      <p>Selected <output id=selection></output></p>
      <div id=actions></div>
      <div role=alert id=refusal></div>
      <p>Pending <output id=pending>0</output></p><p>Request <output id=issued>0</output></p>
      <script>(${mountChoice.toString()})('${message.wasm}','${packet}')</script>`];
  }));
}

function mountChoice(wasm,packet) {
  const decode=text=>Uint8Array.from(atob(text),c=>c.charCodeAt(0));
  const module=new WebAssembly.Module(decode(wasm));
  const api=new WebAssembly.Instance(module,{}).exports;
  const {options,initial,actions}=JSON.parse(new TextDecoder().decode(decode(packet)));
  const shown=initial===null?null:String(initial);
  const view=id=>document.getElementById(id);
  view('selection').textContent=shown??'Select a value';
  const pending=new Set();
  let last=0n, picked=null;
  for(const [i,action] of actions.entries()) {
    const button=document.createElement('button');
    button.id='action'+i;
    button.textContent='pick' in action?'Pick '+(action.pick||'empty value'):'Finish request '+action.answer;
    button.onclick=event=>{
      if(!event.isTrusted)return;
      if('pick' in action) {
        const next=action.pick, offered=options.some(value=>String(value)===next);
        const change=api.preference_change(pending.size,shown===next,picked===next);
        const ticket=api.preference_pick(true,offered,change,pending.size,last);
        view('issued').textContent=String(ticket);
        if(ticket>0n) {
          last=ticket;
          picked=next;
          pending.add(ticket);
          view('refusal').textContent='';
        }
      } else {
        const id=BigInt(action.answer);
        const effect=api.preference_answer(true,pending.has(id),id,last);
        if(effect)pending.delete(id);
        if(effect===2)view('refusal').textContent=action.message;
      }
      view('pending').textContent=String(pending.size);
    };
    view('actions').append(button);
  }
}
