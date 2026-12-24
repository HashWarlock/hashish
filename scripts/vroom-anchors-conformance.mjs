// Node 24. Compare a single writer's ordered Markdown edits in one lineage.
// Read only pinned Git objects. No npm install, network, folding or concurrency.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--write','--check'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-anchors-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const source=name=>git('cat-file','blob',root+'/src/things/'+name+'.ts');
const mutations=source('text-mutations'), anchors=source('text-anchor'), text=source('thing-text');
function functions(file,names) {
  return names.map(name=>{
    const start=file.indexOf('function '+name+'('),end=file.indexOf('\n}',start);
    assert.ok(start>=0 && end>start,'Missing Pi function '+name);
    return file.slice(start,end+2);
  }).join('\n');
}
const code=[
  'export function bind(IdList,Text,ChangeSet) {',
  ...['DELETE_SLACK','EMPTY','DROPPED'].map(name=>{
    const line=mutations.match(new RegExp('^((?:export )?)(const '+name+'[^;]*;)','m'));
    assert.ok(line,'Missing Pi constant '+name);
    return line[2];
  }),
  functions(anchors,['anchorOf','placeOf']),
  functions(mutations,['stateOf','textOf','applyMutation','insert','remove','deleteRange',
    'splitsPair','isHigh','isLow','commonStretch','changeOf','deleteOf']),
  functions(text,['quoted','replacementsAsMutations','textAsMutations','appliedAll','stretchAsMutations']),
  'return {stateOf,anchorOf,quoted,replacementsAsMutations,textAsMutations,applyMutation,appliedAll,stretchAsMutations};',
  '}',
].join('\n');
const js=stripTypeScriptTypes(code,{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const {bind}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

// Minimal adapters for articulated 1.4.0 and CodeMirror. Keep every ID in
// insertion order, even when its character is deleted. insertAfter inserts
// immediately before any tombstones on the right. No position arithmetic
// about the selected range is performed by this adapter.
class IdList {
  constructor(rows=[]) { this.rows=rows }
  static new() { return new IdList() }
  at(index) { return this.rows.filter(row=>!row.deleted)[index].id }
  find(id) { return this.rows.findIndex(r=>r.id.bunchId===id.bunchId && r.id.counter===id.counter) }
  isKnown(id) { return this.find(id)>=0 }
  has(id) { const at=this.find(id); return at>=0 && !this.rows[at].deleted }
  indexOf(id,bias) {
    const index=this.find(id);
    assert.ok(index>=0);
    const before=this.rows.slice(0,index).filter(row=>!row.deleted).length;
    return before-Number(!!this.rows[index].deleted && bias==='left');
  }
  insertAfter(before,id,count) {
    const index=before===null ? 0 : this.find(before)+1;
    assert.ok(before===null || index>0);
    const added=Array.from({length:count},(_,i)=>({id:{bunchId:id.bunchId,counter:id.counter+i}}));
    return new IdList([...this.rows.slice(0,index),...added,...this.rows.slice(index)]);
  }
  delete(id) {
    const rows=this.rows.slice(), index=this.find(id);
    assert.ok(index>=0);
    rows[index]={id,deleted:true};
    return new IdList(rows);
  }
}
class Text {
  constructor(value) { this.value=value }
  static empty=new Text('');
  static of(lines) { return new Text(lines.join('\n')) }
  get length() { return this.value.length }
  toString() { return this.value }
  sliceString(a,b) { return this.value.slice(a,b) }
  replace(a,b,insert) { return new Text(this.value.slice(0,a)+insert+this.value.slice(b)) }
}
const ChangeSet={
  empty:()=>({iterChanges(){}}),
  of:({from,to,insert})=>({iterChanges:fn=>fn(from,to,from,from+insert.length,insert)}),
};
const pi=bind(IdList,Text,ChangeSet);

let sequence=0;
const bunch=()=>String(++sequence);
const initial=value=>pi.stateOf(value,bunch());
const select=(state,start,end)=>pi.anchorOf(state.ids,'local',start,end);
function result(state,anchor) {
  const [quote]=pi.quoted({lineage:'local',text:state},[anchor],'sample');
  if (quote.kind==='deleted') return 0;
  assert.equal(quote.text,state.text.toString().slice(quote.from,quote.to));
  const last={bunchId:anchor.end[0],counter:anchor.end[1]};
  return quote.from*8192+quote.to+(!state.ids.has(last) ? 33554432 : 0);
}
function stretch(state,start,end,inserted) {
  const changes=pi.stretchAsMutations(state,start,end,'x'.repeat(inserted),bunch);
  return pi.appliedAll(state,changes,[]);
}

// Obtain each interval from Pi's actual deletion and optional insertion.
// Whole-text writes use commonStretch. Exact replacements can deliberately
// remove and recreate the same text, changing its IDs without changing bytes.
function apply(state,changes) {
  let step;
  for (const mutation of changes) {
    const applied=pi.applyMutation(state,mutation);
    assert.equal(applied.kind,'applied');
    const {from,to,insert}=applied.change;
    if (!step) step={start:from,end:to,inserted:insert.length};
    else {
      assert.equal(from,step.start);
      assert.equal(from,to);
      step.inserted=insert.length;
    }
    state=applied.state;
  }
  return {state,step};
}
const whole=[],replace=[];
for (const [before,after] of [
  ['abc','abc'],['',''],['','first'],['last',''],['abc','xabc'],['abc','abcx'],
  ['abc','axc'],['ababa','abXaba'],['one\r\ntwo','one\ntwo'],['a😀b','a🧩b'],
  ['🗻','🗼🗻'],['𐀏x','𐐏x'],['x👩‍🔧y','x👩‍✈️y'],['e\u0301','é'],['a\tb','a中\tb'],
]) {
  const text=initial(before);
  const {state,step}=apply(text,pi.textAsMutations({text},after,undefined,bunch));
  assert.equal(state.text.toString(),after);
  whole.push({before,after,steps:step?[step]:[]});
}
for (const [before,...pairs] of [
  ['abc',['b','b']],['abc',['abc','']],['# Plan\r\nShip',['Ship','Test'],['Plan','Draft']],
  ['a😀b',['😀','x'],['xb','🙂!'],['a','']],
  ['abcde',['d','xy'],['e','!'],['a','🐝']],['abcde',['bcd',''],['a','abcd']],
  ['éxy',['é','e\u0301'],['xy','\n'],['\n','xy'],['e\u0301','é']],
]) {
  const text=initial(before);
  const edits=pairs.map(([old,value])=>({old,new:value}));
  const changes=pi.replacementsAsMutations({text},edits,bunch),steps=[];
  let state=text;
  for (const edit of edits) {
    const next=apply(state,changes.splice(0,edit.new ? 2 : 1));
    steps.push(next.step);
    state=next.state;
  }
  assert.equal(changes.length,0);
  replace.push({before,edits,after:state.text.toString(),steps});
}

// Named walks retain the same two original character IDs throughout.
const walks=[];
function walk(name,units,start,end,...edits) {
  let state=initial('a'.repeat(units));
  const anchor=select(state,start,end),steps=[];
  for (const [from,to,inserted] of edits) {
    state=stretch(state,from,to,inserted);
    steps.push({from,to,inserted,expected:result(state,anchor)});
  }
  walks.push({name,units,start,end,steps});
}
walk('insert before first and after last',5,1,4,[1,1,2],[6,6,2]);
walk('insert and remove inside',5,1,4,[2,2,2],[2,4,0]);
walk('replace first and insert at new start',5,1,4,[1,2,2],[3,3,1]);
walk('replace last and append twice',5,1,4,[3,4,2],[5,5,1],[6,6,1]);
walk('delete final ID then replace outside',5,1,4,[3,4,0],[3,4,2]);
walk('delete then reinsert identical length',5,1,4,[1,4,0],[1,1,3]);
walk('replace entire selection',5,1,4,[1,4,3]);
walk('new interior text survives both original boundaries',5,1,4,[2,2,2],[1,2,0],[3,5,0],[3,3,1]);
walk('live last unit at limit',4096,4095,4096,[0,0,0],[4095,4096,0]);
walk('deleted edge at limit',4096,4094,4096,[4095,4096,0],[0,0,1],[4096,4096,0]);

// Every range, every interval and three insertion lengths. To exercise
// the right bias independently, delete one extra selected ID first.
// Hash the ordered packed results as unsigned little-endian words.
const sweeps=[];
for (let units=1;units<=8;units++) for (const gone of [0,1]) {
  const hash=createHash('sha256'),word=Buffer.alloc(4);
  let count=0,deleted=0,marked=0;
  const before=initial('a'.repeat(units+gone));
  for (let start=0;start<units;start++) for (let end=start+1;end<=units;end++) {
    const anchor=select(before,start,end+gone);
    const state=gone ? stretch(before,end,end+1,0) : before;
    assert.equal(result(state,anchor),start*8192+end+gone*33554432);
    for (let from=0;from<=units;from++) for (let to=from;to<=units;to++) {
      for (const inserted of [0,1,3]) {
        const value=result(stretch(state,from,to,inserted),anchor);
        count++;
        if (value===0) deleted++;
        if (value>=33554432) marked++;
        word.writeUInt32LE(value);
        hash.update(word);
      }
    }
  }
  sweeps.push({units,gone,count,deleted,marked,sha256:hash.digest('hex')});
}
const fixture={revision,whole,replace,walks,sweeps};
const target=new URL('../hashish/internal/roomfs/testdata/pi-anchors.json',import.meta.url);
const bytes='{\n  "revision": "'+revision+'",\n'+['whole','replace','walks','sweeps'].map(name=>
  '  "'+name+'": [\n'+fixture[name].map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]').join(',\n')+'\n}\n';
if (mode==='--write') writeFileSync(target,bytes);
else assert.equal(readFileSync(target,'utf8'),bytes,'Roam Markdown anchor behavior changed');
console.log('Markdown anchors',whole.length,'whole writes,',replace.length,'exact batches,',walks.length,'walks,',
  sweeps.reduce((sum,s)=>sum+s.count,0),'single intervals',mode);
