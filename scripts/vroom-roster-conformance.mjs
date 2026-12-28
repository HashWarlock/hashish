// Run the pinned Radius roster reader and refresh loop with real Pi schema
// validation, an in-memory organization endpoint, a clock and a fake host.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {registerHooks,stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--check','--write'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const file=path=>git('cat-file','blob',revision+':'+path+'.ts');
const plugin=name=>file('apps/roam/plugins/radius/'+name);
const piece=(source,start,end='\n}')=>{
  const i=source.indexOf(start),j=source.indexOf(end,i);
  assert.ok(i>=0 && j>i,start);
  return source.slice(i,j+end.length);
};
const api=plugin('radius-api'),reader=plugin('organization-roster'),sync=plugin('roster-sync');
const oracle=[
  'import {arr,lit,obj,opt,str} from "./chord/src/contracts/schema.ts";',
  'import {compile} from "./schema/src/index.ts";',
  'const messages={message:()=>""},radiusError=()=>Error("Rejected");',
  'const radiusPlugin={name:"radius"},rosterProvider=gateway=>gateway;',
  'const withAbortSignal=(abortSignal,ctx)=>({...ctx,abortSignal});',
  'const reportError=(_title,_reason,ctx)=>ctx.track.reported=true;',
  'async function sleep(ms,ctx){ctx.track.delay=ms;ctx.tick()}',
  'async function radiusRequest(gateway,bearer,method,path,ctx){return ctx.request(gateway,bearer,method,path)}',
  file('apps/roam/src/api/v1/shared/check-value').replace(/^import .+;$/gm,''),
  piece(api,'export function open<'),piece(api,'export function checked<'),
  reader.slice(reader.indexOf('const Roster =')),
  piece(sync,'const REFRESH_MS',';'),piece(sync,'const RETRY_MS',';'),
  sync.slice(sync.indexOf('async function syncWhileConnected(')),
  'export {syncWhileConnected};',
].join('\n');
const sources=new Map([['pin:/oracle.ts',oracle]]);
for(const path of ['chord/src/contracts/schema',
  ...['index','builders','validator','checks','resolver','shared','annotations','coerce','compiler','explain']
    .map(name=>'schema/src/'+name)]) sources.set('pin:/'+path+'.ts',file('packages/'+path));
const hooks=registerHooks({
  resolve(name,{parentURL}) {
    const url=name==='@earendil-works/pi-schema'?'pin:/schema/src/index.ts':new URL(name,parentURL).href;
    assert.ok(sources.has(url),'Unexpected dependency '+url);
    return {url,shortCircuit:true};
  },
  load(url) {return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};},
});
const pi=await import('pin:/oracle.ts').finally(()=>hooks.deregister());

const member=(user_id,display_name,...ids)=>({user_id,display_name,email:user_id+'@example.invalid',groups:ids.map(id=>({id}))});
const me=member('owner','Owner','g');
const a=member('a','  Ada  ','g','missing');
const b=member('b',' ','g','@members');
const base=[me,a,b];
const team={id:'g',name:'Design'};
const all=[team,{id:'empty',name:'No members'},{id:'@members',name:'Members'}];
const cases=[];
function add(name,members=base,groups=all) {
  cases.push({name,members:JSON.stringify({ok:true,members,extra:true}),groups:JSON.stringify({ok:true,groups})});
}
add('ordinary');
add('missing memberships',[me,{user_id:'a',email:'a@example.invalid'}],[]);
add('repeated user',[a,a]);
add('repeated group',base,[team,team]);
add('same email',[a,{...b,email:a.email}]);
add('empty group id',[{...a,groups:[{id:''}]}]);
add('invalid member id',[{...a,user_id:''}]);
add('blank name',[{...b,email:' '}]);
add('long display',[member('max','A'.repeat(201))]);
add('oversized group',base,[{...team,name:'A'.repeat(201)}]);
add('no display',[{user_id:'x',email:'  person@example.invalid  ',groups:[]}]);
add('malformed membership',[{...a,groups:[null]}]);
add('missing email',[{user_id:'x',groups:[]}]);
add('bad members',null);
add('bad groups',base,null);
add('disconnected group',base,[]);
add('empty roster',[],[]);
add('connecting account',[me]);
add('reconnected');
const controller=new AbortController();
let current=0;
const access={gateway:'https://issuer.invalid',principal:'owner',organization:'org',token:async ()=>'synthetic'};
const track={};
const source={value:null,set(value){this.value=value;}};
const syncTarget={
  groupSource:source,
  flow:{async syncPeople({members,exclude}) {
    cases[current].people=members.filter(m=>m.subject!==exclude).map(m=>({user:m.subject,name:m.name}));
  }},
  people:{async syncPluginGroups({groups}) {
    cases[current].teams=groups.map(g=>({id:g.subject,name:g.name,members:g.members}));
  }},
};
const context={
  track,
  request(gateway,bearer,method,path) {
    assert.equal(gateway,access.gateway);
    assert.equal(bearer,'synthetic');
    assert.equal(method,'GET');
    assert.match(path,/^\/v1\/organizations\/org\/(members|groups)$/);
    return Promise.resolve(new Response(cases[current][path.split('/').at(-1)]));
  },
  tick() {
    const row=cases[current++];
    row.stage=row.teams!==undefined?2:row.people!==undefined?1:0;
    row.people??=[];row.teams??=[];
    row.delay=track.delay;row.reported=!!track.reported;track.reported=false;
    assert.equal(source.value?.kind==='verified',row.stage===2);
    if(current===cases.length) controller.abort();
  },
};
await pi.syncWhileConnected(access,syncTarget,controller.signal,context);
assert.ok(current===cases.length && cases.some(r=>r.reported) && cases.some(r=>r.stage===2));
const target=new URL('../hashish/internal/roomroster/testdata/pi-roster.json',import.meta.url);
const content=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write') writeFileSync(target,content);
else assert.equal(readFileSync(target,'utf8'),content);
console.log('Pinned Pi Radius',cases.length,'refreshes,',cases.filter(r=>r.reported).length,'sustained failure reports');
