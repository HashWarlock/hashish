import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import '../../hashish/internal/canvas/tabs.js';

const {key,target,drop,reply,share,events}=globalThis.VroomTabControls;
const fixture=name=>JSON.parse(readFileSync(new URL(
  '../../hashish/internal/dashboard/testdata/pi-pane-'+name+'.json',import.meta.url),'utf8'));
const commands=fixture('controls');

test('the installed V module and host match Pi key registrations and observable callbacks',()=>{
  assert.equal(commands.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  assert.equal(commands.bindings.length,24);
  assert.equal(commands.scenarios.length,24);
  assert.equal(key(59,false,true,false,true,false),1);
  assert.equal(key(59,false,true,false,true,true),0);
  assert.deepEqual(commands.bindings.at(-1),{id:'select-all',key:'mod+a'});
  assert.equal(key(97,false,true,false,false,false),2);
  assert.equal(key(97,false,true,false,true,false),0);
  const keys=commands.bindings.slice(0,-1).map(({key:binding,args},i)=>{
    const [prefix,second]=binding.split(' ');
    assert.equal(prefix,'mod+;');
    const token=second.split('+').at(-1),shift=second.startsWith('shift+');
    if(args!==undefined)assert.equal(Number(token),args);
    const code=token.length===1?token.charCodeAt(0):['','left','right','up','down'].indexOf(token);
    assert.equal(key(code,true,false,shift,false,false),i+3,binding);
    assert.equal(key(code,false,false,shift,false,false),0,binding);
    assert.equal(key(code,true,false,shift,false,true),0,binding);
    return {code,shift};
  });
  for(const {kind,focused,narrow,zoom,outcomes} of commands.scenarios) {
    // The two source test trees are rows of two groups. The delivery host
    // omits h and marks p3 non-closable. The native tree replay checks the
    // visibility projection and neighbour algorithm independently.
    const row=commands[kind].children.map(g=>({...g,tabs:g.tabs.filter(id=>id!=='h')}));
    const at=row.findIndex(g=>g.tabs.includes(focused));
    const near=dir=>dir==='left'?row[at-1]:dir==='right'?row[at+1]:undefined;
    const group={...row[at],active:focused,zoomed:zoom};
    const actual=keys.map(({code,shift})=>
      events(key(code,true,false,shift,false,narrow),focused,group,near,focused!=='p3'));
    assert.deepEqual(actual,outcomes,JSON.stringify({kind,focused,narrow,zoom}));
  }
});

test('all 121 pinned hit points handle quarter boundaries and corner ties',()=>{
  const edges=['center','left','right','top','bottom'];
  assert.equal(commands.drops.length,121);
  for(const {x,y,edge} of commands.drops)
    assert.equal(edges[drop(x,y)],edge,String([x,y]));
  for(const v of [-2147483648,-1,10001,2147483647]) {
    assert.equal(drop(v,5000),-1);
    assert.equal(drop(0,v),-1);
  }
});

test('Wasm pair fractions agree with pinned small sides, clamps and drag increments',()=>{
  const pairs=fixture('tree').pairs;
  assert.equal(pairs.length,35);
  const calls=fixture('cases').cases.flatMap(c=>c.calls).filter(c=>c.name==='pairShare');
  assert.ok(calls.length>0);
  for(const entry of [...pairs,...calls]) {
    const {a,b,delta,share:expected}=entry;
    const min=entry.min??Math.min(a,b,.1),max=entry.max??(a+b-min);
    const got=share(a,b,delta,min,max);
    assert.ok(Math.abs(got-expected)<1e-14,JSON.stringify({entry,got}));
  }
  for(const args of [[0,.5,1,.1,.4],[.5,.5,NaN,.1,.9],[.4,.6,.3,.6,.1],[.5,.5,.1,.1,2]])
    assert.equal(share(...args),-1);
});

test('numbered tabs, traversal, stale offsets and over-capacity groups',()=>{
  for(let n=-1;n<=50;n++)for(let at=-1;at<=50;at++)for(let action=14;action<=26;action++) {
    const index=action===15?(at+n-1)%n:action===16?(at+1)%n:action-17;
    const valid=n>=2&&n<=48&&at>=0&&at<n&&action>=15&&action<=25&&
      index>=0&&index<n&&at!==index;
    assert.equal(target(action,at,n),valid?index:-1);
  }
});

test('late replies cannot repopulate a withdrawn surface or replay a write',()=>{
  for(const live of [false,true])for(const same of [false,true])for(const allowed of [false,true])
    for(const write of [false,true])for(const expected of [-1,0,4,2147483646,2147483647])
      for(const got of [-1,0,1,3,4,5,2147483647]) {
        const valid=allowed&&expected>=0&&(write?got===expected+1:got>=expected);
        const decision=!live||!same?0:valid?1:write?2:0;
        assert.equal(reply(live,same,allowed,write,expected,got),decision);
      }
});

test('personal tile prefix requires focus, one second and an assigned second key',()=>{
  const personal=globalThis.VroomTabControls.dashboardKey;
  assert.equal(personal(true,false,true,false,true,107,false,0,false),1);
  assert.equal(personal(true,false,true,false,false,107,false,0,false),0);
  assert.equal(personal(true,false,false,false,false,27,true,20,false),2);
  for (const code of [48,57,97,122]) {
    for (const elapsed of [-1,0,999,1000,1001])
      assert.equal(personal(true,false,false,false,false,code,true,elapsed,true),elapsed>=0&&elapsed<=1000?3:0);
    for (const flags of [[false,false,false,false,false],[true,true,false,false,false],
      [true,false,true,false,false],[true,false,false,true,false],[true,false,false,false,true]])
      assert.equal(personal(...flags,code,true,100,true),0);
    assert.equal(personal(true,false,false,false,false,code,true,100,false),0);
    assert.equal(personal(true,false,false,false,false,code,false,100,true),0);
  }
});
