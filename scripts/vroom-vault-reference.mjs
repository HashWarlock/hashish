// Pinned Pi Keychain logic with an in-memory stand-in for the OS.
// All material below is synthetic. No security executable is launched.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';

export async function vaultReference(roam,block,load,SECRET_KEY_BYTES,PluginError) {
  const source=block(roam('plugins/secrets/macos-vault'),'const SERVICE =','function security(');
  const secretError=kind=>new PluginError('pi.secrets.'+kind);
  function environment(initial) {
    const items=new Map(),buffers=[];
    let serial=0,writes=0;
    if(initial!==undefined)items.set('first',initial);
    const backend=load(source,'macKeychainBackend',{
      Buffer,createHash,secretError,SECRET_KEY_BYTES,MacKeychainKind:{name:'synthetic'},
      randomBytes:n=>{
        const buffer=Buffer.alloc(n,++serial);
        buffers.push(buffer);
        return buffer;
      },
      security:async(args,_ctx,input)=>{
        let code=0,output=Buffer.alloc(0);
        if(args[0]==='find-generic-password'){
          const id=args[args.indexOf('-a')+1];
          if(!items.has(id))code=44;
          else output=Buffer.from(items.get(id)+'\n');
        }else{
          assert.deepEqual(args,['-i']);
          buffers.push(input);
          const found=/ "-a" "([a-z-]+)" "-l" "[^"]+" -w ([a-f0-9]{64})(?: |$)/.exec(input.toString().trim());
          assert.ok(found,'unexpected synthetic add request');
          const [,id,record]=found;
          if(items.has(id))code=45;
          else {items.set(id,record);writes++}
        }
        buffers.push(output);
        return {code,output};
      },
    });
    return {
      backend,
      stored:()=>items.size,
      writes:()=>writes,
      cleared:()=>buffers.every(buffer=>!buffer.some(b=>b!==0)),
    };
  }
  const tests=[];
  const it=(name,run)=>tests.push({name,run});
  const vaultBackendCases=load(block(roam('src/api/v1/testing/vault-kit'),'export function vaultBackendCases('),
    'vaultBackendCases',{it,describe:(_,run)=>run(),assert,context:{},SECRET_KEY_BYTES,PluginError,createHash});
  const mac=roam('plugins/secrets/test/macos-vault.test');
  let current;
  load(block(mac,'\tvaultBackendCases("the Keychain vault"','\tit("moves a saved secret'),'undefined',{
    vaultBackendCases,it,assert,context:{},ids:{thing:name=>name},temporaryKeychain:async()=>'/synthetic',
    macKeychainBackend:path=>current.backend(path),
  });
  assert.equal(tests.length,7);
  const results=[];
  for(const {name,run} of tests){
    current=environment();
    await run({});
    assert.ok(current.cleared());
    results.push({name,stored:current.stored(),writes:current.writes()});
  }
  assert.equal(results.at(-1).writes,1);
  const records=[];
  for(const [kind,entry] of Object.entries({
    missing:undefined,valid:'ab'.repeat(32),zero:'00'.repeat(32),short:'a'.repeat(63),long:'0'.repeat(65),
    uppercase:'A'.repeat(64),invalid:'0'.repeat(63)+'g',prefix:'0x'+'f'.repeat(62),
    newline:'0'.repeat(63)+'\n',space:' '.repeat(64),nul:'0'.repeat(63)+'\x00',
  })){
    const state=environment(entry);
    const b=state.backend('/synthetic');
    async function attempt(operation) {
      try {return await operation()}
      catch(error){assert.ok(error instanceof PluginError);return error.code.split('.').at(-1)}
    }
    const read=()=>attempt(async()=>{
      const key=await b.loadKey('first','f'.repeat(64),{});
      key.fill(0);return 'loaded';
    });
    const first=await read();
    assert.equal(state.writes(),0);
    const provision=await attempt(async()=>{
      const fp=await b.provisionKey('first',{});
      const again=await b.provisionKey('first',{});
      assert.equal(again,fp);
      const key=await b.loadKey('first',fp,{});
      assert.equal(key.length,32);key.fill(0);
      return 'registered';
    });
    assert.ok(state.cleared());
    records.push({kind,first,provision,writes:state.writes()});
  }
  return {results,records};
}
