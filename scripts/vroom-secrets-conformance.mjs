// Execute Pi's pinned authenticated envelope and Secrets contract tests.
// Only synthetic fixtures. Fixed nonces are confined to interop vectors.
import assert from 'node:assert/strict';
import {isDeepStrictEqual} from 'node:util';
import {createCipheriv,createDecipheriv,createHash,randomBytes,timingSafeEqual} from 'node:crypto';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

const read=name=>source('plugins/secrets/'+name+'.ts');
class PluginError extends Error{
  constructor(code,message,details){super(message);this.code=code;this.details=details}
}
const messages={message:key=>key},secretsPlugin={id:key=>'pi.secrets.'+key};
const standins={messages,secretsPlugin,PluginError};
const backends=read('vault-backends'),server=read('contract.server');
const errors=evaluate(backends.slice(backends.indexOf('export const SECRET_KEY_BYTES')),standins,
  '{secretError,sanitizeVaultError,SECRET_KEY_BYTES}');
const MAX_SECRET_VALUE_BYTES=evaluate(server.slice(server.indexOf('export const MAX_SECRET_VALUE_BYTES'),server.indexOf('const SecretToken')),{},'MAX_SECRET_VALUE_BYTES');
const contract=evaluate(server.slice(server.indexOf('export async function withSecret')),standins,
  '{withSecret,valueDamaged,valueUnavailable}');
const crypto={createCipheriv,createDecipheriv,createHash,randomBytes,MAX_SECRET_VALUE_BYTES,...errors,secretsPlugin};
const wire=read('secret-encryption'),exportsOfWire='{encrypt,decrypt,seal,unseal}';
const primary=evaluate(wire,crypto,exportsOfWire);
const tests=[];
const suite={...standins,...errors,...contract,...primary,assert,timingSafeEqual,MAX_SECRET_VALUE_BYTES,
  ids:{thing:x=>x},context:{},describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn})};
for(const path of ['secret-encryption','contract.server'])evaluate(read('test/'+path+'.test'),suite);
assert.equal(tests.length,10);
for(const test of tests)await test.fn();

const secret=read('vault-selection');
const stub=()=>null;
const selection=evaluate(secret,{obj:stub,union:stub,str:stub,nul:stub,lit:stub,ThingId:null,
  checkValue:()=>undefined,...errors},'{advanceVaultSelection,checkedVaultSelection,keyFor,usesVault}');
const settings=read('vault-settings.server');
const controls={...standins,isDeepStrictEqual,SECRETS_OWNER:'secrets',admitOwner:stub,checkValue:stub,
  FileVaultKind:{name:'file'},VaultSettings:'settings',Things:'things',ThingKinds:'kinds',ThingInterfaces:'interfaces',
  VaultMigration:'migration',EncryptedValueStore:'values',ThingRecords:'records',ServerRuntime:'runtime',
  VaultBackends:'backends',navigator:{locks:{request:(_key,_options,fn)=>fn()}},
  vaultBackendLookup:()=>({byKind:()=>({kind:'system'}),forKey:()=>({kind:'system'})}),
  withVaultKey:async(_v,_k,_ctx,fn)=>fn()};
const {positionOf,savedThings,serveVaultSettings}=evaluate(settings,controls,'{positionOf,savedThings,serveVaultSettings}');
const a={vault:'1'.repeat(64),fingerprint:'2'.repeat(64)},b={vault:'3'.repeat(64),fingerprint:'4'.repeat(64)};
const states=[null,{target:{...b,fingerprint:null}},{target:b},{source:b}].map(activeMigration=>({primaryVault:a,activeMigration}));
const commands=[{kind:'prepare',vault:b.vault},{kind:'verify',target:b},{kind:'switch'},{kind:'cancel'},{kind:'complete'},
  {kind:'prepare',vault:a.vault},{kind:'verify',target:{...b,fingerprint:a.fingerprint}},{kind:'verify',target:{...b,vault:a.vault}}];
const transitions=states.map(state=>{
  selection.checkedVaultSelection(state);
  const next=commands.map(change=>{
    try{
      const result=selection.advanceVaultSelection(state,change);
      selection.checkedVaultSelection(result);
      const m=result.activeMigration;
      return m===null?0:'source' in m?3:m.target.fingerprint===null?1:2;
    }catch(e){assert.equal(e.code,'pi.secrets.vault-failed');return -1}
  });
  const roles=[a.vault,b.vault,'5'.repeat(64)].map(vault=>{
    if(!selection.usesVault(state,vault))return 0;
    try{return selection.keyFor(state,vault)===a?1:2}
    catch(e){assert.equal(e.code,'pi.secrets.access-denied');return 3}
  });
  return {position:positionOf(state),roles,next};
});
const bindings=Array.from({length:70},(_,i)=>({thing:'item-'+(i%67),token:(i+1).toString(16).padStart(64,'0')}));
const inventory=await savedThings({bindings:{all:{page:async(_,limit,ctx,{after=0})=>{
  assert.equal(limit,64);
  return {items:bindings.slice(after,after+limit),next:after+limit<bindings.length?after+limit:undefined};
}}}},{isBound:async()=>true},{});
assert.equal(inventory.length,67);

// Run the actual owner handler. The external keychain, lock and Chord
// references are stand-ins. Capture the decisions at every visible step.
const settingsCases=[];
for(const [stage,state] of states.entries()){
  const calls=[];
  const refs={migration:{
    status:async()=>state,
    cancel:async()=>{calls.push('cancel');return null},
    prepare:async()=>calls.push('prepare'),
    switchVault:async()=>{calls.push('switch');return {primaryVault:b}},
    finish:async()=>calls.push('finish')
  },things:{kindOf:async()=>'system'},values:{selection:{value:state}}};
  const self={get:id=>refs[id],registry:()=>({value:{dataDir:'test'}}),derive:stub,on:stub,writable:stub,follow:stub};
  let owner;
  serveVaultSettings({serve:(_key,make)=>{owner=make({},{person:'owner'},null,self)}});
  for(const kind of ['start','resume','cancel','stale']){
    calls.length=0;
    const at=positionOf(state);
    if(kind==='stale')at.primary='9'.repeat(64);
    let result;
    try{
      await owner.change({at,action:{kind:kind==='stale'?'start':kind,destination:'system'}},{});
      result=calls.join(',');
    }catch(e){
      assert.ok(e instanceof PluginError);
      result=e.code;
    }
    settingsCases.push({stage,kind,result});
  }
}
const migration=read('vault-migration'),visits=[],moves=[],discards=[],bounds=[];
const {moveCiphertext}=evaluate(migration.slice(migration.indexOf('const MOVE_PAGE')),{
  keyFor:selection.keyFor,SECRETS_OWNER:'secrets',decrypt:row=>{visits.push(row.token);return new Uint8Array([1])},
  withVaultKey:async(_v,_k,_ctx,fn)=>fn(),encryptForVault:async(_,binding,vault)=>({...binding,vault:vault.vault})
},'{moveCiphertext}');
const items=Array.from({length:19},(_,i)=>({thing:'app',token:String(i+1),vault:i%2?a.vault:b.vault}));
await moveCiphertext({isBound:async({token})=>Number(token)<18},{
  rows:{all:{page:async(_,limit,ctx,{after=0})=>{
    bounds.push(limit);
    return {items:items.slice(after,after+limit),next:after+limit<items.length?after+limit:undefined};
  }}},
  move:async({row})=>moves.push(row.token),discard:async({token})=>discards.push(token)
},{forKey:stub},states[3],{});
assert.deepEqual(bounds,[16,16]);
assert.equal(visits.length,17);
assert.deepEqual(discards,['19']);
assert.equal(moves.length,9);

// Execute the reference put and startup sweep, including ambiguous
// delivery after reservation, value insertion and record promotion.
const operations=read('server');
let attempt=0;
const {put,recoverWrites}=evaluate(operations.slice(operations.indexOf('const PUT_ATTEMPTS'),operations.indexOf('const FileVaultProvisioner'))+
  operations.slice(operations.indexOf('async function put(')),{
    ...errors,SECRETS_OWNER:'pi.secrets',BACKGROUND_CONTEXT:{},creationLock:stub,
    navigator:{locks:{request:(_,__,fn)=>fn({})}},newToken:()=>String(++attempt),
    encryptForVault:async(_,binding)=>binding
  },'{put,recoverWrites}');
const writes=[];
for(const fault of ['none','collision','exhausted','reserve','insert','changed','before','after','unclear','remove']){
  attempt=0;
  let pending=null,live=false,stored=false,returned=false,interrupted=true;
  const things={checkThing:async()=>{},reserve:async record=>{
    if(fault==='exhausted'||(fault==='collision'&&attempt===1))return {kind:'collision'};
    pending=record;
    if(fault==='reserve')throw new Error('interrupted');
    return {kind:'reserved'};
  },commit:async()=>{
    if(fault==='changed')return {kind:'changed'};
    if(fault==='before'||fault==='unclear')throw new Error('interrupted');
    live=true;pending=null;
    if(fault==='after')throw new Error('interrupted');
    return {kind:'committed'};
  },pending:async()=>pending,cancelPending:async()=>{pending=null},isBound:async()=>{
    if(interrupted&&fault==='unclear')throw new Error('unavailable');
    return live;
  }};
  const values={vaultSelection:async()=>states[0],insert:async()=>{
    stored=true;
    if(fault==='insert')throw new Error('interrupted');
    return {kind:'inserted'};
  },discard:async()=>{stored=false},rows:{all:{page:async(_,limit)=>{
    assert.equal(limit,50);
    return {items:stored?[{token:String(attempt),thing:'app'}]:[]};
  }}}};
  try{await put(things,values,{},()=>'system','test','app',new Uint8Array([1]),{});returned=true}
  catch(e){assert.ok(e instanceof PluginError||e.message==='interrupted')}
  if(fault==='remove')live=false;
  interrupted=false;
  await recoverWrites(things,values,{});
  assert.equal(pending,null);
  assert.equal(live,stored);
  writes.push({fault,attempts:attempt,returned,live});
}
assert.deepEqual(writes.filter(row=>row.live).map(row=>row.fault),['none','collision','after']);

const key=Buffer.from(Array.from({length:32},(_,i)=>i+1));
const binding={vault:a.vault,thing:'deploy/α "east"',token:'6'.repeat(64)};
let byte=0;
const fixed=evaluate(wire,{...crypto,randomBytes:n=>Buffer.alloc(n,++byte)},exportsOfWire);
const vectors=[];
for(const value of [Buffer.alloc(0),Buffer.from([0,13,128,255]),Buffer.from('synthetic Vroom value')]){
  const row=fixed.encrypt(binding,value,key),sealed=fixed.seal(binding.vault,value,key);
  assert.deepEqual(primary.decrypt({...binding,...row},key),value);
  assert.deepEqual(primary.unseal(sealed,key),value);
  vectors.push({value:value.toString('hex'),row,sealed});
}
key.fill(0);
save('internal/roomsecrets/testdata/pi-secrets.json',{tests:tests.map(t=>t.name),binding,vectors,transitions,inventory,
  settingsCases,sweep:{visits,moves,discards,bounds},writes});
console.log('Secrets: '+tests.length+' pinned callbacks, 6 wire vectors, 32 transitions, 12 custody checks, 70 inventory bindings, 16 settings decisions, 19 sweep decisions, '+writes.length+' put and recovery cases');
