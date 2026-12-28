// Run the pinned invite implementation for an existing, signed-in person.
// The in-memory adapter below supplies one workspace, its role rows, a test
// clock and synthetic identity answers. No network or sign-in service runs.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const object=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(object('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const read=name=>object('cat-file','blob',tree+'/src/things/'+name+'.ts');
const open=read('people').match(/^export function linkOpen\([\s\S]+?^}/m)[0];
const js=stripTypeScriptTypes(read('invites')+'\n'+open,{mode:'strip'})
  .replace(/^import \{[^}]*\} from "[^"]+";/gm,'').replace(/^export /gm,'');
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*(?:import|export)\b/m);
const created=1800000000000;
let now,owner;
const deps={
  epochNow:()=>now,epochPlus:(a,b)=>a+b,uuidv7:()=>'test',newToken:()=>'fixture',
  hashToken:x=>x,matchesHash:(x,y)=>x===y,NO_TARGET:'',NO_PERSON:'',NO_GROUP:'',
  sourceKey:JSON.stringify,partyKey:JSON.stringify,callerOf:x=>x,pathOf:s=>s.split('/'),
  shareCheck:()=>({allowed:()=>owner}),Invites:'links',Roles:'roles',
  query:()=>({where:()=>({orderBy:()=>({})})}),
};
const {InviteWrites,linkOpen,redeemerOf,refusedRedemption}=Function(...Object.keys(deps),
  '"use strict";\n'+js+'\nreturn {InviteWrites,linkOpen,redeemerOf,refusedRedemption};')(...Object.values(deps));

async function exercise(role,scenario){
  now=created;
  owner=true;
  const tables={invites:'links',roles:'roles'};
  const data=new Map();
  const tx={
    get:(table,key)=>table==='links' && data.get(table)?.invite!==key.invite?undefined:data.get(table),
    put:(table,row)=>data.set(table,row),delete:table=>data.delete(table),
    page:()=>({items:[]}),deleteWhere:()=>{},
    async *rows(table){if(data.has(table)) yield data.get(table)},
  };
  const cache={workspaces:{get:()=>({pathText:'dispatch/'})}};
  const roles={put:(tx,row)=>tx.put('roles',row)};
  const store=new InviteWrites(tables,cache,{isLive:()=>true},{},roles);
  const workspace='dispatch',by={kind:'person',person:'owner'};
  const {link,invite}=await store.create(tx,{workspace,role,by});
  const {expiresAt,uses}=data.get('links');
  assert.equal(expiresAt,created+604800000);
  assert.equal(uses,1);
  const known=scenario!=='removed recipient';
  const ask={reads:{persons:{get:()=>known?{name:'Sam'}:undefined}}};
  async function accept(){
    try {
      return await store.redeem(tx,link,redeemerOf('sam'),checked=>{
        if(!checked.permission.allowed(ask)) throw checked.permission.refusal();
        checked.structure(ask);
      });
    }catch(e){return refusedRedemption(e)}
  }
  const used=['replay','withdraw accepted','after deadline'].includes(scenario);
  const withdrawn=scenario.startsWith('withdraw');
  if(used) assert.equal((await accept()).kind,'joined');
  if(withdrawn) await store.revoke(tx,{retiring:{sources:new Set()}},{workspace,invite,removePeople:true});
  if(scenario==='lost authority') owner=false;
  if(scenario==='last millisecond') now=expiresAt-1;
  if(scenario==='deadline') now=expiresAt;
  if(scenario==='expired'||scenario==='after deadline') now=expiresAt+1;
  const available=data.has('links') && linkOpen(data.get('links'),now);
  const result=await accept();
  const assigned=data.get('roles')?.role??'';
  return {role,scenario,created,expires:expiresAt,now,owner,known,used,withdrawn,available,
    joined:result.kind==='joined',assigned,reason:result.reason??''};
}
const rows=[];
for(const role of ['viewer','editor']){
  for(const name of ['accept','last millisecond','deadline','expired','replay','withdraw pending',
    'withdraw accepted','after deadline','lost authority','removed recipient']){
    rows.push(await exercise(role,name));
  }
}
const target=new URL('../hashish/internal/storage/testdata/pi-invitations.json',import.meta.url);
const content=JSON.stringify({revision,rows},null,2)+'\n';
if(mode==='--write') writeFileSync(target,content);
else assert.deepEqual(JSON.parse(readFileSync(target,'utf8')),JSON.parse(content));
console.log('Pinned Pi invitations',rows.length,'cases,',rows.filter(r=>r.joined).length,'successful redemptions');
