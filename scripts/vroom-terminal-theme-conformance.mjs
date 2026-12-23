// Node 24. Execute pinned Chord themes, callbacks and preferences with
// synthetic registry signals and an in-memory document. No terminal I/O.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode]=process.argv.slice(2);
if(!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-terminal-theme-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':packages/chord';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
const source=name=>git('cat-file','blob',root+'/src/'+name+'.ts');
function excerpt(source,from,until){
  const start=source.indexOf(from),end=until?source.indexOf(until,start):source.length;
  assert.ok(start>=0&&end>start,'Missing pinned excerpt '+from);
  return source.slice(start,end);
}
// Replace host registration and delivery, leaving the actual follow,
// first-pick suppression, facet callbacks and retention code intact.
const adapters=`
const Themes={}, BACKGROUND_CONTEXT={};
const withAbortSignal=signal=>({signal});
const followValue=async(source,cb,ctx)=>source.follow(cb,ctx.signal);
const defineFacet=fn=>fn,defineDocument=(name,options)=>options;
const local=name=>name,preferenceContract=name=>name;
const obj=v=>v,union=v=>v,str=v=>v,nul=()=>null,map=v=>v,method=v=>v;
`;
const checks=git('cat-file','blob',revision+':packages/schema/src/checks.ts');
const code=stripTypeScriptTypes([adapters,
  excerpt(source('surfaces/themes'),'export const FALLBACK_THEMES'),
  excerpt(source('tui/theme'),'export class TerminalTheme'),
  excerpt(source('surfaces/active-theme'),'export async function followActiveTheme'),
  excerpt(source('surfaces/preference'),'const MAX_PICKS'),
  excerpt(source('surfaces/theme-choice'),'const ThemeId'),
  excerpt(checks,'export function codePoints','export function stringCheck'),
  'export {MAX_PICKS,ThemeId,lengthOk};',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(code,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'));
assert.equal(pi.ThemeId[0].max,128);
assert.equal(pi.MAX_PICKS,10000);
const themes={
  ...Object.fromEntries(Object.values(pi.FALLBACK_THEMES).map(t=>[t.id,t])),
  night:{id:'night',name:'Night',mode:'dark',colors:{accent:'#224466',extra:'#9172aA'}},
  other:{id:'night',name:'Other',mode:'dark',colors:{accent:'#010101'}},
  dusk:{id:'dusk',name:'Dusk',mode:'dark',colors:{accent:'#ffff00'},tui:{accent:'007',bg:'255',extra:'256'}},
  paper:{id:'paper',name:'Paper',mode:'light',colors:{bg:'#fffcfe',fg:'#001122'}},
  empty:{id:'',name:'Empty',mode:'light',colors:{},tui:{fg:'#33dd66',accent:'not a colour'}},
};
const hex=s=>Buffer.from(s).toString('hex');
const styles=[],listeners=[],traces=[],bounds=[];
for(const depth of ['truecolor','256']){
  const ui=new pi.TerminalTheme(themes.night,depth);
  const log=[];
  const removeA=ui.onChange(()=>log.push('a '+ui.theme.name));
  const removeB=ui.onChange(()=>log.push('b '+ui.theme.name));
  for(const [i,[id,theme]] of Object.entries(themes).entries()){
    if(i===2){removeA();removeA()}
    if(i===4)removeB();
    ui.set(theme);
    for(const role of ['fg','bg','accent','extra','unknown']){
      for(const text of ['','Vroom','🛠 · 出荷']){
        styles.push({depth,id,role,text:hex(text),fg:hex(ui.fg(role,text)),bg:hex(ui.bg(role,text))});
      }
    }
  }
  listeners.push({depth,log});
}
const pick=(dark=null,light=null)=>({dark,light});
const P=(dark,light)=>({kind:'pick',pick:pick(dark,light)});
const R=(...themes)=>({kind:'registry',themes});
const M=mode=>({kind:'mode',mode});
const stop={kind:'stop'};
async function run(mode,initial,...steps){
  const writes=[];
  let release=0,pushRegistry,pushChoice;
  const registry={follow(fn,signal){
    pushRegistry=value=>{if(!signal.aborted)fn(value)};
    pushRegistry(initial.map(k=>themes[k]));
  }};
  const choice={pick:{follow(fn,signal){
    pushChoice=value=>{if(!signal.aborted)fn(value)};
  }},release(){release++}};
  const client={registry:async()=>registry,hold:()=>choice};
  const watcher=await pi.followActiveTheme(client,mode,active=>writes.push(active.name),{});
  const start=writes.splice(0);
  for(const e of steps){
    if(e.kind==='pick')pushChoice(e.pick);
    if(e.kind==='registry')pushRegistry(e.themes.map(k=>themes[k]));
    if(e.kind==='mode')watcher.setMode(e.mode);
    if(e.kind==='stop')watcher.stop();
    e.writes=writes.splice(0);
  }
  assert.equal(release,1);
  traces.push({mode,initial,start,steps});
}
for(const mode of ['dark','light']){
  for(const first of [pick(),pick('night','paper'),pick('dusk',''),pick('missing','missing')]){
    await run(mode,['night','dusk','paper','empty'],P(first.dark,first.light),P(first.dark,first.light),
      M('dark'),M('light'),P('dusk',''),R('dusk','paper'),R(),R('empty','night'),{...stop},
      R('dusk'),P('night'));
  }
  await run(mode,[],R(),M('light'),R('paper','empty'),P('dusk','paper'),R('dusk'),M('dark'),{...stop});
  await run(mode,['night','other','empty'],P('night',''),R('other','night','paper'),M('dark'),{...stop});
  await run(mode,['paper'],{...stop},P('dusk',''),R('night','dusk'));
}
for(const word of ['x','ç','中','🙂','e\u0301','🇺🇸']){
  for(const count of [0,1,63,64,65,127,128,129]){
    bounds.push({word:hex(word),count,allowed:pi.lengthOk(word.repeat(count),0,pi.ThemeId[0].max)});
  }
}

// Project the actual preference facet onto one synthetic document. Seed
// prefixed keys at the retention threshold to avoid 10k full enumerations.
let state,store,createChoice;
const host={principalKey:principal=>principal,serve(name,factory){
  const self={
    document(definition) {
      assert.equal(definition.persist,true);
      state=definition.initial();
      return {read:()=>state,change:async update=>update(state)};
    },
    derive([input],compute){return {read:()=>compute([input.read()])}},
    get:()=>store,
  };
  if(name==='chord.themes.picks') store=factory({},self);
  else{
    assert.equal(name,'chord.themes.choice');
    createChoice=id=>factory({},id,self);
  }
}};
pi.themeChoiceFacet()(host);
const seed=pi.MAX_PICKS-1;
for(let i=0;i<seed;i++)state.picks['~'+i]=pick('night');
const changes=[];
for(const id of ['0','__proto__','42','constructor','42','new','~0','new','toString']){
  const value=['42','new'].includes(id)?pick('dusk',''):pick('night','paper');
  await createChoice(id).choose(value,{});
  const reads=['0','1','2','3','4','5','42','__proto__','constructor','new','~0','toString','guest']
    .map(principal=>({principal,pick:createChoice(principal).pick.read()}));
  changes.push({id,value,reads,size:Object.keys(state.picks).length});
}
const rows=table=>'[\n    '+table.map(entry=>JSON.stringify(entry)).join(',\n    ')+'\n  ]';
const content='{\n  "revision": "'+revision+'",\n  "themes": '+JSON.stringify(themes)+
  ',\n  "styles": '+rows(styles)+',\n  "listeners": '+rows(listeners)+',\n  "traces": '+rows(traces)+
  ',\n  "bounds": '+rows(bounds)+',\n  "seed": '+seed+',\n  "changes": '+rows(changes)+'\n}\n';
const path=new URL('../hashish/internal/chord/testdata/pi-terminal-theme.json',import.meta.url);
if(mode==='--write')writeFileSync(path,content);
else assert.ok(readFileSync(path,'utf8')===content,'Pinned terminal theme outputs changed');
const steps=traces.flatMap(trace=>trace.steps);
console.log('Chord terminal themes:',styles.length,'style pairs,',listeners.length,'listener logs,',
  traces.length,'traces,',steps.length,'events,',traces.flatMap(t=>t.start).length+steps.flatMap(s=>s.writes).length,
  'writes,',bounds.length,'ID checks,',changes.flatMap(c=>c.reads).length,'choice reads',mode);
