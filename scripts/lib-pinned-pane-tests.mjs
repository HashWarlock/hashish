// Run the original Pi assertions. Record only the tree API calls made
// directly by those test bodies. Internal helpers remain Pi's own code.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {evaluate,source,revision} from './lib-pinned-roam.mjs';

export function replayTreeTests(mode) {
  const tests=source('plugins/layout/test/tree.test.ts');
  const lines=[...tests.matchAll(/^\s*\bit\("/gm)].map(m=>tests.slice(0,m.index+m[0].indexOf('it')).split('\n').length);
  const api=['paneTree','panesOf','groupsOf','groupOf','applyPaneEdit','closePane','closePanes',
    'keepPane','keepPanes','markPending','movePane','neighbourOf','openPane','openPending',
    'pairShare','parsePaneTree','splitPane','splitRange','zoomedGroup','zoomPane'];
  let fresh=0;
  const crypto={getRandomValues(words){words[1]=++fresh;return words;}};
  const pi=evaluate(source('plugins/layout/tree.ts'),{crypto},'{MIN_SHARE,'+api.join(',')+'}');
  const nodes=[],keys=new Map(),cases=[];
  // Intern equal subtrees. The 56-way split uses the same 55 groups
  // repeatedly. Parse probes keep the original, possibly malformed JSON.
  function tree(n){
    if(!n)return -1;
    const row=n.kind==='group'?n:{...n,children:n.children.map(tree)};
    const key=JSON.stringify(row);
    if(!keys.has(key))keys.set(key,nodes.push(row)-1);
    return keys.get(key);
  }
  let calls;
  const wrapped=Object.fromEntries(api.map(name=>[name,(...args)=>{
    const [n,p,g,x]=args,id='g-'+(fresh+1).toString(16).padStart(16,'0');
    const got=pi[name](...args);
    const index=()=>tree(n);
    function edit(edit,after=got,focus,replaced){
      return {before:index(),edit,after:tree(after),fresh:id,focus,replaced};
    }
    const observation=()=>{
      switch(name){
        case 'paneTree':return {tabs:n,after:tree(got)};
        case 'parsePaneTree':return {raw:n,after:tree(got)};
        case 'pairShare':return {a:n,b:p,delta:g,share:got};
        case 'splitRange':return {a:n,b:p,...got};
        case 'keepPanes':return {before:index(),allowed:pi.panesOf(n).filter(p),after:tree(got)};
        case 'panesOf':return {before:index(),order:got};
        case 'groupsOf':return {before:index(),groups:got.map(tree)};
        case 'groupOf':case 'zoomedGroup':case 'neighbourOf':
          return {before:index(),pane:p,direction:g,after:tree(got)};
        case 'applyPaneEdit':return edit(p);
        case 'movePane':return edit({kind:'move',pane:p,paneGroup:g,before:x});
        case 'splitPane':return edit({kind:'split',pane:p,paneGroup:g,edge:x});
        case 'openPane':return edit({kind:'open',pane:p,anchor:g});
        case 'keepPane':return edit({kind:'keep',pane:p});
        case 'openPending':return edit({kind:'pending',pane:p,paneGroup:g},got.tree,undefined,got.replaced);
        case 'markPending':return edit({kind:'mark',pane:p},got.tree,undefined,got.replaced);
        case 'closePane':return edit({kind:'close',closed:[p]});
        case 'closePanes':return edit({kind:'close',closed:p,focused:g},got.tree,got.focus);
        case 'zoomPane':return edit({kind:'zoom',pane:p});
        default:assert.fail(name);
      }
    };
    calls.push({name,...observation()});
    return got;
  }]));
  // Register before executing, as node:test does. Earlier cases refer
  // to shared fixtures declared after the enclosing describe call.
  const registered=[];
  const it=(title,run)=>registered.push({title,run});
  evaluate(tests,{assert,it,describe:(_title,fn)=>fn(),MIN_SHARE:pi.MIN_SHARE,...wrapped});
  for(const {title,run} of registered){
    const line=lines[cases.length];
    calls=[];
    assert.equal(run(),undefined);
    assert.ok(calls.length && line,title);
    cases.push({line,title,calls});
  }
  assert.equal(lines.length,43);
  assert.equal(cases.length,lines.length);
  const total=cases.reduce((n,t)=>n+t.calls.length,0);
  const output=JSON.stringify({revision,nodes,cases})+'\n';
  const file=new URL('../hashish/internal/dashboard/testdata/pi-pane-cases.json',import.meta.url);
  if(mode==='--write')writeFileSync(file,output);
  else assert.equal(readFileSync(file,'utf8'),output,'Pinned pane cases changed');
  console.log(cases.length,'Pi tree cases,',total,'direct calls,',nodes.length,'distinct nodes');
}
