// Execute the original VCS session tests against the native V host. See
// docs/vroom/PI-LICENSE. Replace the Pi server fixture, paths and RPC codec.
// Every call starts a new process with a fresh grant over the same store.
import assert from 'node:assert/strict';
import {execFileSync,spawnSync} from 'node:child_process';
import {mkdir,mkdtemp,realpath,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {dirname,basename,join} from 'node:path';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {git,gitEnv} from '../test/integration/git-review-fixture.mjs';

import {withReviewer} from './vroom-git-suites.mjs';
const test=source('plugins/vcs/test/vcs-object.test.ts');
const tests=[];
const w={device:'build',session:'d852d764-5ba4-4c66-ba92-13e36315cb91',
  owner:{name:'owner',in:['d852d764-5ba4-4c66-ba92-13e36315cb91']}};
let mount;
const person=async(_server,principal)=>principal;
const refused=async(promise,kind,reason)=>assert.rejects(promise,error=>{
  assert.equal(error.refusal,true);
  if(kind)assert.equal(error.kind,kind);
  if(reason)assert.equal(error.reason,reason);
  return true;
});

function session(binary,who){
  const agent=who.kind==='worker';
  const member=agent?who.session===w.session:who.in.includes(w.session);
  const person=agent?'worker':who.name;
  function call(op,args={},at={machine:w.device,folder:w.dir}){
    assert.equal(dirname(at.folder),mount);
    const root='/'+basename(at.folder);
    const q={op,person,agent,root,machine:at.machine,mode:member?'':'removed',...args};
    const child=spawnSync(binary,[mount,git,JSON.stringify(q)],{encoding:'utf8',timeout:60000});
    if(child.error)throw child.error;
    if(child.status===2){
      assert.equal(child.stdout,'');
      const code=child.stderr.trim();
      assert.ok(['Review unavailable','nothingToSend','notYours'].includes(code));
      // Translate the generic workspace denial for a known fixture location.
      const reason=code==='Review unavailable' && root==='/elsewhere'?'outsideFolders':code;
      throw Object.assign(new Error(code),{refusal:true,reason,kind:code==='nothingToSend'?'invalid':'forbidden'});
    }
    assert.equal(child.status,0,child.stderr);
    assert.equal(child.stderr,'');
    return JSON.parse(child.stdout);
  }
  call('admit');
  const range=(at,span)=>span?{...span,review:call('stack',{},at).review}:{};
  return {
    async stack({at}){
      const read=call('repository',{},at);
      if(read.kind==='none')return {kind:read.kind};
      assert.equal(read.stack.root,'/'+basename(at.folder));
      return {kind:read.kind,stack:{...read.stack,root:at.folder}};
    },
    async files({at,range:r}){return call('files',range(at,r),at);},
    async patch({at,range:r,path}){return call('patch',{...range(at,r),path},at);},
    async comment({at,anchor:a,body}){
      return {comment:call('comment',{...range(at,a.range),path:a.path,side:a.side,line:a.line,
        end_line:a.endLine,quote:a.quote,body},at)};
    },
    async reply(args){return {comment:call('reply',args)};},
    async list(){
      return call('list').map(row=>{
        assert.equal(row.anchor.root,'/project');
        return {...row,anchor:{...row.anchor,root:w.dir,endLine:row.anchor.end_line}};
      });
    },
    async edit(args){return call('edit',args);},
    async remove(args){return call('remove',args);},
    async resolve(args){return call('resolve',args);},
    async send({requestId}){return {sent:call('send',{request:requestId})};},
  };
}

const start=test.indexOf('function repository(');
assert.ok(start>0);
const repository=evaluate(test.slice(start),{
  assert,w,person,refused,context:{},Vcs:{},join,tmpdir,rm,realpath,writeFile,
  describe(_name,fn){fn();},it(name,fn){tests.push({name,fn});},
  async mkdtemp(prefix){
    const leaf=basename(prefix)==='pi-roam-vcs-none-'?'empty':'elsewhere';
    const folder=join(mount,leaf);
    await mkdir(folder);
    return folder;
  },
  execFileSync(command,args,{cwd}){
    assert.equal(dirname(cwd),mount);
    assert.ok(['git','sh'].includes(command));
    return execFileSync(command==='git'?git:command,args,{cwd,env:gitEnv});
  },
},'repository');
assert.equal(tests.length,9);
await withReviewer(async binary=>{
  w.server={host:{root:async(fn,_ctx,{principal})=>fn({get:async()=>session(binary,principal)})}};
  for(const {name,fn} of tests){
    mount=await realpath(await mkdtemp(join(tmpdir(),'vroom-comments-')));
    try{
      w.dir=join(mount,'project');
      await mkdir(w.dir);
      repository(w.dir);
      await fn();
      console.log('PASS',name);
    }finally{await rm(mount,{recursive:true,force:true});}
  }
});
