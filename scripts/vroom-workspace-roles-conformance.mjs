// Exercise the upstream pure role table and deciding rows. The World
// suite needs the separate Pi host and is not counted here.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function cut(text,start,end){
  const from=text.indexOf(start),to=end?text.indexOf(end,from+start.length):text.length;
  assert.ok(from>=0 && to>from,start);
  return text.slice(from,to);
}
function compile(text,env,expr){
  const js=stripTypeScriptTypes(text.replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(env),'"use strict";\n'+js+'\nreturn '+expr)(...Object.values(env));
}
const levels=source('src/things/rungs.ts');
const access=source('src/things/access-rules.ts');
const suite=source('test/things/role-at.test.ts');
const api=compile([
  cut(levels,'export const RUNGS =',';')+';',
  cut(levels,'export function higherRole'),
  cut(source('src/things/role-at.ts'),'export const NO_ROLE'),
  cut(source('src/things/contract.ts'),'export const AGENT_KEY_PREFIX','/** The party whose key'),
  'class AccessProbe { #partyPresentAt(){throw Error("unexpected meeting")} ',
  cut(access,'\tmanages(managedBy:', '\n\t}\n')+'\n}',
  cut(access,'\tgroupAccess(group:', '\n\t}\n')+'\n}}',
].join('\n'),{admin:'admin'},'{roleAt,AccessProbe}');
const tests=[],runs=[];
const normalized=a=>({role:a.role,at:a.decided?.at??'',party:a.decided?.partyKey??'',extras:a.extras});
function roleAt(parties,walk,rows){
  const result=api.roleAt(parties,walk,rows), grants=[];
  for(const {at} of walk)for(const party of [parties.own,...parties.groups]){
    const row=rows.row(at,party),elevated=rows.elevated(at,party);
    if(row||elevated)grants.push({at,party,role:row?.role??'none',extras:row?.extras??[],elevated});
  }
  runs.push({...parties,walk:walk.map(s=>({at:s.at,is_private:s.private})),grants,answer:normalized(result)});
  return result;
}
compile([
  cut(suite,'type Row =','describe("who wins, through the World"'),
  cut(suite,'describe("the deciding row and plugin roles"'),
].join('\n'),{assert,admin:'admin',viewer:'viewer',participant:'participant',editor:'editor',
  roleAt,describe:(_,run)=>run(),it:(name,run)=>tests.push({name,run})},'null');
for (const test of tests)await test.run();
assert.ok(tests.length>=20 && runs.length>=tests.length);

// Each place has a personal and group slot. Cross all missing/None/rung
// combinations with a privacy boundary and direct or group elevation.
const axes=['','none','viewer','participant','editor','admin'];
const hashes=[];
for(let boundary=0;boundary<3;boundary++)for(let lift=0;lift<3;lift++){
  const digest=createHash('sha256');
  for(let n=0;n<1296;n++){
    const walk=['leaf','root'].map((at,i)=>({at,private:boundary===i+1}));
    const row=(at,key)=>{
      const slot=(at==='root'?2:0)+(key==='g'?1:0);
      const role=axes[Math.floor(n/6**slot)%6];
      return role ? {role,extras:['x'+slot,'same']} : undefined;
    };
    const elevated=(at,key)=>at==='root' && lift===(key==='p'?1:2);
    const a=normalized(api.roleAt({own:'p',groups:['g']},walk,{row,elevated}));
    digest.update([a.role,a.at,a.party,a.extras.join(',')].join('|')+'\n');
  }
  hashes.push(digest.digest('hex'));
}
const groups=[];
for (const manager of ['people','workspace','plugin'])for(let mask=0;mask<32;mask++){
  const [found,owner,admin,member,together]=[1,2,4,8,16].map(bit=>!!(mask&bit));
  const probe=new api.AccessProbe();
  probe.reads={groups:{get:()=>found?{managedBy:{kind:manager,workspace:'family'}}:undefined}};
  probe.roleAt=()=>({role:admin?'admin':'editor'});
  const who={entries:{owner,groups:member?['group/club']:[]}};
  const answer=probe.groupAccess('club',who,{kind:together?'met':'none'});
  groups.push({found,manager,owner,admin,member,together,answer});
}
assert.equal(groups.length,96);
const artifact=JSON.stringify({revision,tests:tests.map(t=>t.name),runs,hashes,groups})+'\n';
const path=new URL('../hashish/internal/roomroles/testdata/pi-workspace-roles.json',import.meta.url);
if(mode==='--write')writeFileSync(path,artifact);
else assert.equal(readFileSync(path,'utf8'),artifact,'Workspace roles fixture differs');
console.log('Workspace roles:',tests.length,'original tests,',runs.length,'answers,',
  hashes.length*1296,'walks and',groups.length,'group decisions');
