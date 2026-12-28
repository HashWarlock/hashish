// The pinned runner and native tests construct the same private histories.
// Fixed metadata makes commit IDs and complete patch texts comparable.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {delimiter, dirname, join, resolve} from 'node:path';

export const git = process.env.PATH.split(delimiter)
  .filter(Boolean).map(dir => resolve(dir,process.platform==='win32'?'git.exe':'git')).find(existsSync);
assert.ok(git);
export const gitEnv = {
  PATH:process.env.PATH, ...(process.platform==='win32'?{SystemRoot:process.env.SystemRoot}:{}),
  GIT_CONFIG_NOSYSTEM:'1', GIT_CONFIG_GLOBAL:'/dev/null', GIT_TERMINAL_PROMPT:'0',
  GIT_DEFAULT_HASH:'sha1', GIT_ALLOW_PROTOCOL:'none', LC_ALL:'C',
  GIT_AUTHOR_NAME:'Ann', GIT_AUTHOR_EMAIL:'ann@example.com',
  GIT_COMMITTER_NAME:'Ann', GIT_COMMITTER_EMAIL:'ann@example.com',
};

export async function project(run) {
  const mount=realpathSync(mkdtempSync(join(tmpdir(),'vroom git ')));
  const root=join(mount,'project');
  try {
    mkdirSync(root);
    let tick=1700000000;
    function command(...args) {
      const stamp=String(tick)+' +0000';
      return execFileSync(git,args,{cwd:root,encoding:'utf8',stdio:['ignore','pipe','pipe'],
        env:{...gitEnv,GIT_AUTHOR_DATE:stamp,GIT_COMMITTER_DATE:stamp}}).trim();
    }
    command('init','-q','-b','main','--object-format=sha1');
    for(const [key,value] of [['core.autocrlf','false'],['core.filemode','false'],['core.abbrev','7']])
      command('config',key,value);
    function put(name,value) {
      const file=join(root,name);
      mkdirSync(dirname(file),{recursive:true});
      writeFileSync(file,value);
    }
    function commit(title) {
      tick++;
      command('add','-A');
      command('commit','-qm',title);
      return command('rev-parse','HEAD');
    }
    await run({mount,root,command,put,commit});
  } finally { rmSync(mount,{force:true,recursive:true}); }
}

// Retain every public field except the host-local review token, physical
// root and wall time of the synthetic working entry.
export async function scenarios(call) {
  const results=[];
  await project(async env => {
    const {command,put,commit}=env;
    let review;
    async function check(label,op,fields={}) {
      const request={op,...fields};
      const answer=await call(env,request,review);
      if(op==='stack') {
        review=answer.review;
        delete answer.review;
        answer.root='/project';
        answer.base??=null;
        for(const row of answer.revisions) if(row.kind==='working') row.at=0;
      }
      results.push({label,request,answer});
      return answer;
    }
    const range=(from='working',to='working')=>({from,to});
    const files=(label,span=range(),folder='')=>check(label,'files',{...span,folder});
    const patch=(label,path,span=range(),full=false)=>check(label,'patch',{...span,path,full});
    await check('unborn','stack');
    put('a.txt','one\ntwo\nthree\n');
    await check('first working entry','stack');
    await files('before first commit');
    const base=commit('Base');
    await check('local main','stack');
    await files('root change',range(base,base));
    await patch('root patch','a.txt',range(base,base));
    command('switch','-qc','topic');
    put('a.txt','one\n2\nthree\n');
    const first=commit('Change two');
    put('b.txt','bee\n');
    const second=commit('Add b');
    await check('clean topic','stack');
    put('a.txt','one\n2\nthree\nfour\n');
    put('new.txt','fresh\n');
    await check('dirty topic','stack');
    await files('entire branch',range(first));
    await files('one commit',range(first,first));
    await files('uncommitted');
    await patch('one commit only','a.txt',range(first,first));
    await patch('two commits','b.txt',range(first,second));
    await patch('new file','new.txt');
    await patch('full working file','a.txt',range(),true);
    command('mv','b.txt','renamed file.txt');
    put('a.txt','one\n2\nTHREE\nfour\n');
    command('add','a.txt');
    put('a.txt','zero\none\n2\nTHREE\nfour\n');
    put('media.bin',Buffer.from([1,0,2]));
    put('notes.txt','last line');
    await check('staged, unstaged and new','stack');
    await files('mixed working changes');
    await patch('staged and unstaged edit','a.txt');
    await patch('rename','renamed file.txt');
    await patch('binary','media.bin');
    await patch('final line without newline','notes.txt');
    const third=commit('Rename and edit');
    await check('committed changes','stack');
    await files('committed rename and binary',range(third,third));
    await patch('committed rename','renamed file.txt',range(third,third));
    for(let i=0;i<100;i++) put('out/run/'+i+'.json','{}\n');
    await check('generated folder','stack');
    await files('innermost new folder');
    put('out/README.md','runs\n');
    put('a.txt','five\n');
    await check('generated and manual changes','stack');
    await files('top folder');
    await files('folder expanded',range(),'out');
    await files('folder contents',range(),'out/run');
    const generated=commit('Runs');
    await check('committed folder','stack');
    await files('new folder in a commit',range(generated,generated));
    for(let i=0;i<100;i++) put('out/run/more-'+i+'.json','{}\n');
    await check('existing folder','stack');
    await files('existing folder remains expanded');
    command('update-ref','refs/remotes/origin/release',first);
    command('symbolic-ref','refs/remotes/origin/HEAD','refs/remotes/origin/release');
    await check('remote default takes precedence','stack');
    command('switch','--detach','-q',third);
    await check('detached HEAD','stack');
  });
  return results;
}
