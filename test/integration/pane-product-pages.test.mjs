import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import '../../hashish/internal/canvas/apps.js';

const {display,fallback,tile,select,pick,searchable,matches}=globalThis.VroomPageOrder;
const file=new URL('../../hashish/internal/roomregistry/testdata/pi-page-order.json',import.meta.url);
const pi=JSON.parse(readFileSync(file,'utf8'));

test('a history token cannot replace a current user, product or read grant',()=>{
  for(let n=0;n<16;n++) {
    const [person,product,read,present]=[1,2,4,8].map(mask=>!!(n&mask));
    const action=display(person,product,read,present);
    assert.equal(action,person && product && read ? present?2:1:0);
    assert.equal(tile(action>0,true,false),person && product && read);
    assert.equal(tile(action>0,false,false),false);
    assert.equal(tile(action>0,true,true),false);
    assert.equal(fallback(action===1,'view','workspace'),action===1?2:0);
  }
});

test('the browser and the native registry select the same available view',()=>{
  assert.equal(pi.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  let views=0, apps=0;
  for(const {query,shown,selection,selected} of pi.choices) {
    if(!selection)continue;
    const settings=['workspace','thing'].includes(query.target);
    const i=select(shown.length,shown.indexOf(query.asked),settings?shown.indexOf(query.preferred):-1,settings);
    assert.equal(i===-2?'none':i===-1?'settings':'view',selection);
    assert.equal(shown[i]??'',selected);
    views++;
  }
  for(const {op,registry,rows,face,expected} of pi.cases) {
    if(op!=='pick')continue;
    const names=new Set(registry.entries.map(a=>a.id));
    const asked=face.kind==='app' && names.has(face.id);
    const inherited=rows.findLast(row=>names.has(row.app));
    const code=pick(registry.loading,face.kind==='view',asked,!!inherited);
    assert.equal(['none','loading','app','app'][code],expected.kind);
    assert.equal(code===2?face.id:code===3?inherited.app:'',expected.id);
    apps++;
  }
  assert.equal(views,22);
  assert.equal(apps,20);
});

test('the default is an explicit target view or its own settings',()=>{
  for(const kind of ['workspace','thing','person','group']){
    assert.equal(fallback(false,'view',kind),0);
    assert.equal(fallback(true,'loading',kind),1);
    assert.equal(fallback(true,'view',kind),2);
    assert.equal(fallback(true,'settings',kind),['workspace','thing'].includes(kind)?3:0);
    for(const state of ['app','unavailable','failed','none']) assert.equal(fallback(true,state,kind),0);
  }
});

test('a large switcher searches listed titles with folded word prefixes',()=>{
  assert.equal(searchable(6),false);
  assert.equal(searchable(7),true);
  assert.equal(matches('Café des Arts','ar cafe'),true);
  assert.equal(matches('Café des Arts','afé'),false);
  assert.equal(matches('Tâche ７','7 tac'),true);
  assert.equal(matches('Any',' '),true);
});
