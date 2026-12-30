import {replayControls} from './lib-pinned-pane-controls.mjs';
import {replayTreeTests} from './lib-pinned-pane-tests.mjs';
// Replay only the pinned layout plugin. Supply repeatable group IDs for comparison.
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
const file='apps/roam/plugins/layout/tree.ts';
const body=stripTypeScriptTypes(source(file).replace(/^export /gm,''));
assert.doesNotMatch(body,/\bimport\s*[('"]|^\s*import\s/m);
let fresh=0;
const crypto={getRandomValues(words){words[1]=++fresh;return words;}};
const pi=Function('crypto','"use strict";\n'+body+
  '\nreturn {paneTree,panesOf,groupsOf,applyPaneEdit,neighbourOf,openPane,replacePane,openPending,markPending,closePanes,parsePaneTree,keepPanes,pairShare,splitRange};')(crypto);
const data={revision,steps:[],reads:[],pairs:[]};
let tree=pi.paneTree([]);
const id=n=>'g-'+n.toString(16).padStart(16,'0');
const step=(kind,options={})=>{
  const edit={kind,...options},next=id(fresh+1);
  let replaced=null,focus=null;
  switch(kind){
    case 'open': tree=pi.openPane(tree,edit.pane,edit.anchor);break;
    case 'replace': tree=pi.replacePane(tree,edit.pane,edit.next);break;
    case 'pending': ({tree,replaced}=pi.openPending(tree,edit.pane,edit.paneGroup));break;
    case 'mark': ({tree,replaced}=pi.markPending(tree,edit.pane));break;
    case 'close': ({tree,focus}=pi.closePanes(tree,edit.closed,edit.focused));break;
    case 'filter': tree=pi.keepPanes(tree,p=>edit.allowed.includes(p))??pi.paneTree([]);break;
    default: tree=pi.applyPaneEdit(tree,edit);
  }
  const neighbours=pi.groupsOf(tree).filter(g=>g.active!==null).map(g=>({
    pane:g.active,
    ids:['left','right','up','down'].map(dir=>pi.neighbourOf(tree,g.active,dir)?.paneGroup??''),
  }));
  data.steps.push({edit,fresh:next,tree,replaced:replaced??'',focus:focus??'',neighbours});
};
const open=(pane,anchor)=>step('open',{pane,anchor});
const split=(pane,paneGroup,edge)=>step('split',{pane,paneGroup,edge});
const move=(pane,paneGroup,before=null)=>step('move',{pane,paneGroup,before});
const resize=(direction,first,second,share)=>step('resize',{direction,first,second,share});
const pending=(pane,paneGroup)=>step('pending',{pane,paneGroup});
const g='g1';
open('board');open('chat','board');open('queue');open('cases');open('audit');
pending('design',g);pending('profile',g);
step('keep',{pane:'profile'});step('mark',{pane:'queue'});step('mark',{pane:'audit'});
step('activate',{pane:'board'});split('audit',g,'top');split('profile',g,'left');
split('cases',g,'right');resize('row',id(3),id(4),0.12);resize('column',id(2),g,0.98);
step('zoom',{pane:'board'});move('board',id(2),'audit');step('zoom',{pane:null});
open('trace');pending('edge',id(2));move('edge',id(1));move('edge',id(1),'chat');
step('replace',{pane:'trace',next:'chat'});step('close',{closed:['board','cases'],focused:'board'});
split('missing',g,'bottom');move('edge','missing');step('zoom',{pane:'missing'});
step('filter',{allowed:['profile','edge','chat']});
step('close',{closed:pi.panesOf(tree),focused:'chat'});
let seed=97541;
const pick=xs=>xs[(seed=Math.imul(1664525,seed)+1013904223>>>0)%xs.length];
const names=Array.from({length:10},(_,i)=>'p'+i);
for(let i=0;i<160;i++){
  const order=pi.panesOf(tree),groups=pi.groupsOf(tree).map(g=>g.paneGroup);
  const pane=pick(order),group=pick(groups);
  const spare=names.filter(n=>!order.includes(n));
  if(order.length<4){open(pick(spare),i%2?pane:undefined);continue;}
  const op=pick(['activate','zoom','pending','split','move','resize','mark','close','open','keep','replace']);
  if(op==='open')open(pick(spare.length?spare:names),pane);
  else if(op==='replace')step(op,{pane,next:pick(names)});
  else if(op==='pending')pending(pick(names),group);
  else if(op==='close')step(op,{closed:[pane,pick(order)],focused:pick(order)});
  else if(op==='resize')resize(pick(['row','column']),groups[0],groups.at(-1),pick([0,0.1,0.25,0.45,0.7,1]));
  else if(op==='split')split(pane,group,pick(['top','bottom','left','right']));
  else if(op==='move')move(pane,group,pick([...order,null]));
  else step(op,{pane});
}
const group=(id,tabs,active=tabs[0],pending=null,zoomed)=>({kind:'group',paneGroup:id,tabs,active,pending,zoomed});
const row=(children,sizes)=>({kind:'split',direction:'row',children,sizes});
const a=group('a',['1','2'],'bad','no',true), b=group('b',['3'],'3','3',true);
for(const raw of [null,{},[],a,row([a,b],[2,3]),row([a,b],[0,1]),row([a,b],[1]),row([a,b],[1,'2']),
  row([a,a],[1,1]),row([a,group('b',['2'])],[1,1]),row([a,group('a',['4'])],[1,1]),row([],[]),
  row([row([a,b],[1,1]),group('empty',[]),group('z',['4'])],[4,2,4]),group('x',[42]),group('x',['a','a'])]){
  data.reads.push({raw,result:pi.parsePaneTree(raw)??null});
}
for(const [a,b] of [[0.5,0.5],[0.1,0.1],[0.02,0.3],[0.33,0.07],[0.7,0.15]])
  for(const delta of [-1,-0.15,-0.001,0,0.001,0.05,1]){
    data.pairs.push({a,b,delta,share:pi.pairShare(a,b,delta),...pi.splitRange(a,b)});
  }
const dest=new URL('../hashish/internal/dashboard/testdata/pi-pane-tree.json',import.meta.url);
const text=JSON.stringify(data)+'\n';
if(mode==='--write')writeFileSync(dest,text);
else assert.equal(readFileSync(dest,'utf8'),text);
console.log(data.steps.length,'pane edits,',data.steps.reduce((n,s)=>n+4*s.neighbours.length,0),
  'neighbours,',data.reads.length,'parse cases and',data.pairs.length,'resizes');
replayTreeTests(mode);
replayControls();
