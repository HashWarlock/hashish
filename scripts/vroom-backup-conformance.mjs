// Compare decisions using pinned Pi functions with in-memory files and fetch.
// No network access, user profiles, local stores or server keys are needed.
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
const read=name=>object('cat-file','blob',tree+'/plugins/backup/'+name+'.ts');
const sync=name=>object('cat-file','blob',revision+':packages/chord/src/sync/'+name+'.ts');
function functions(src,names,env={}) {
  const js=stripTypeScriptTypes(src.replace(/^export /gm,''));
  return Function(...Object.keys(env),'"use strict";\n'+js+'\nreturn {'+names+'}')( ...Object.values(env));
}

const folder=read('folder');
const decision=fn=>folder.match(new RegExp('^(?:async )?function '+fn+'\\([\\s\\S]*?^}', 'm'))[0];
const {foundFolder}=functions(['foundFolder','reached','failed'].map(decision).join('\n'),'foundFolder',{
  isFullPath:path=>path.startsWith('/'),
  placedFolder:async ({present,directory,safe},path)=>{
    if (!present) return {ok:false,error:{code:'not_found'}};
    if (!directory) return {ok:false,error:{code:'not_directory'}};
    if (!safe) return {ok:false,error:{code:'permission_denied'}};
    return {ok:true,value:path};
  },
  pathBelow:(a,b)=>b.startsWith(a+'/') ? b.slice(a.length+1) : undefined,
  messages:{message:id=>id},
});
const folders=[];
for(let mask=0;mask<64;mask++) {
  const [full,reachable,present,directory,outside,safe]=[1,2,4,8,16,32].map(n=>!!(mask&n));
  const path=(full?'/':'')+(outside?'copy':'private/copy');
  const answer=await foundFolder({machine:'one',path},async ()=>{
    if(!reachable) throw new Error('Offline');
    return {env:{present,directory,safe},hidden:['/private']};
  },{});
  const result={found:1,unreachable:0,invalid:-1}[answer.kind];
  assert.ok(Number.isInteger(result));
  folders.push({full,reachable,present,directory,outside,safe,result});
}

// Reproduce the fresh-store rule, empty remote history and session selection.
// Vroom restores the whole shared product snapshot in one transaction.
const restore=read('restore');
const selection=restore.slice(restore.indexOf('export class RestoreRefused'),restore.indexOf('async function pull('))
  +restore.slice(restore.indexOf('const AT_ONCE ='));
const restores=[];
for(const occupied of [false,true]) for(const scenario of ['missing','empty','interrupted','ready']) {
  const {restorePi,RestoreRefused}=functions(selection,'restorePi,RestoreRefused',{
    LOG_START:0,readdir:async ()=>occupied?['existing']:[],tmpdir:()=>'/temp',join:(...s)=>s.join('/'),
    mkdtemp:async p=>p,privateDirectory:async ()=>{},rm:async ()=>{},FileSyncStateStore:class {},
    pull:async id=>id==='server-sample' && scenario==='interrupted'?0:1,targetIdIn:()=>undefined,
  });
  const sessions=[{id:'room-b',head:1},{id:'room-a',head:4},{id:'room.copy',head:2},{id:'hidden',head:0}];
  if(scenario!=='missing') sessions.push({id:'server-sample',head:scenario==='empty'?0:1});
  const remote={sessions:async ()=>({sessions,more:false}),list:async ()=>({batches:[{after:0,device:'sample'}]})};
  let accepted=false;
  try {
    const result=await restorePi('/new',remote,{},{},'sample');
    assert.deepEqual(result,{device:'sample',sessions:['room-a','room-b']});
    accepted=true;
  } catch(error) {
    if(!(error instanceof RestoreRefused)) throw error;
  }
  restores.push({scenario,complete:scenario==='ready',occupied,accepted});
}
assert.equal(restores.filter(r=>r.accepted).length,1);

const radius=read('radius-remote');
const {RadiusSyncRemote,RadiusSyncError}=functions(
  sync('remote').match(/export const SYNC_PROTOCOL = .+;/)[0]+'\n'+radius.slice(radius.indexOf('const PROTOCOL_HEADER')),
  'RadiusSyncRemote,RadiusSyncError');
const transport=[];
for(const upload of [true,false]) for(const code of upload?[201,401,409,500]:[200,401,404,500]) {
  const fetch=async(url,init)=>{
    const req=new Request(url,init);
    assert.equal(req.method,upload?'PUT':'GET');
    assert.equal(req.headers.get('authorization'),'Bearer synthetic');
    assert.equal(req.headers.get('pi-sync-protocol'),'1');
    assert.equal(url.pathname+url.search,'/v1/servers/server1/sync/sessions/vroom-example/batches/0'+(upload?'?to=1':''));
    if(upload) {
      assert.equal(req.headers.get('content-type'),'application/gzip');
      assert.equal(await req.text(),'sample');
    }
    const conflict={error:{code:'slot_taken',details:{to:1,device:'sample'}}};
    return new Response(code===409?JSON.stringify(conflict):'body',{status:code});
  };
  const client=new RadiusSyncRemote(async ()=>({gateway:'https://backup.invalid',serverId:'server1',token:'synthetic'}),fetch);
  let result=0;
  try {
    if(upload) {
      async function* pieces() { yield Buffer.from('sample'); }
      const answer=await client.putBatch('vroom-example',0,1,'sample',pieces(),{});
      result={created:1,exists:-1}[answer.type];
    } else {
      const body=await client.getBatch('vroom-example',0,{});
      result=body===undefined?0:1;
    }
  } catch(error) {
    if(!(error instanceof RadiusSyncError)) throw error;
    assert.equal(error.status,code);
  }
  assert.ok(Number.isInteger(result));
  transport.push({upload,code,result});
}

const {encodeLogLine,decodeLogLine}=functions(sync('lines').replace(/^import type .+;/m,''),'encodeLogLine,decodeLogLine');
const commit={seq:1,nextId:2,writes:[{kind:'document.create',record:{id:1,owner:'hashish',namespace:'session',
  kind:'vroom.backup',history:'rewindable',createdAt:1,revision:1,version:1,fingerprint:''},
  base:{version:1,fingerprint:'',value:'AQID'}}]};
const line=encodeLogLine(commit);
assert.deepEqual(decodeLogLine(line.trimEnd(),1),commit);
const target=new URL('../hashish/internal/roombackup/testdata/pi-backup.json',import.meta.url);
const content=JSON.stringify({revision,folders,restores,transport,line},null,2)+'\n';
if(mode==='--write') writeFileSync(target,content);
else assert.equal(readFileSync(target,'utf8'),content);
console.log('Pinned Pi backup',folders.length,'folder decisions,',restores.length,'restores,',transport.length,'HTTP responses and one Chord line');
