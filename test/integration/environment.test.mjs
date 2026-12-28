// Typed transport for the pinned Pi tests. Readers, watches, filesystem
// changes, process lifetime and all host decisions belong to V.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp,rm,writeFile,rename,mkdir,symlink} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as delay} from 'node:timers/promises';

const number=value=>Number.isSafeInteger(value)?value:-1;
const int=value=>number(value)===(value|0)?number(value):-1;
const result=value=>({ok:true,value});
function convert(reply,fn) {return reply.ok?result(fn(reply.value)):reply;}
const info=({mtime_ms,...fields})=>({...fields,mtimeMs:mtime_ms});

export async function useVroom(binary,shell,cwd,use) {
  const child=spawn(binary,[cwd,shell],{cwd,stdio:['pipe','pipe','inherit'],env:process.platform==='win32'?
    {SystemRoot:process.env.SystemRoot,PATH:dirname(shell)}:{PATH:'/usr/bin:/bin'}});
  const exited=once(child,'exit');
  const lines=createInterface({input:child.stdout});
  const pending=[];
  const watchers=new Set();
  lines.on('line',line=>pending.shift().resolve(JSON.parse(line)));
  lines.on('close',()=>{for (const waiter of pending) waiter.reject(Error('V environment closed'));});
  const send=(op,fields={},context)=>new Promise((resolve,reject)=>{
    if (child.exitCode!==null||child.signalCode!==null) return reject(Error('V environment exited'));
    pending.push({resolve,reject});
    child.stdin.write(JSON.stringify({op,...fields,aborted:!!context?.abortSignal?.aborted})+'\n');
  });
  const env={
    absolutePath:(path,c)=>send('resolve',{path},c),
    writeFile:(path,data,c)=>send('write',{path,data:Buffer.from(data).toString('base64')},c),
    createDir:(path,options,c)=>send('mkdir',{path},c),
    renameFile:(path,dest,c)=>send('rename',{path,dest},c),
    remove:(path,options,c)=>send('remove',{path,flag:!!options?.recursive},c),
    readTextFile:(path,c)=>send('text',{path},c),
    exists:(path,c)=>send('exists',{path},c),
    listFiles:(path,o,c)=>send('list',{path,options:{
      hidden:o?.hidden??true,gitignore:o?.gitignore??true,exclude:o?.exclude??[],
      max_entries:int(o?.maxEntries??50000),max_bytes:int(o?.maxBytes??4194304),timeout_ms:int(o?.timeoutMs??10000),
    }},c),
    async openBinaryReader(path,o,c) {
      return convert(await send('open',{path,flag:!!o?.noFollow},c),id=>({
        info:async ctx=>convert(await send('info',{id},ctx),info),
        read:async (offset,length,ctx)=>convert(await send('read',{id,first:number(offset),last:number(length)},ctx),
          text=>new Uint8Array(Buffer.from(text,'base64'))),
        scanLines:async ({startLine,endLine},ctx)=>convert(await send('scan',{id,first:number(startLine),
            last:number(endLine??Number.MAX_SAFE_INTEGER)},ctx),
          s=>({newlines:s.newlines,start:s.start,end:s.end,firstLineEnd:s.first_line_end,
            lastLineStart:s.last_line_start,selectedBytes:s.selected_bytes,firstLineBytes:s.first_line_bytes})),
        close:()=>send('close',{id}),
      }));
    },
    async openDirReader(path,c) {
      return convert(await send('dir',{path},c),id=>({
        next:async (n,ctx)=>convert(await send('page',{id,limit:int(n)},ctx),
          page=>({entries:page.entries.map(info),done:page.done})),
        close:()=>send('close_dir',{id}),
      }));
    },
    async watch(targets,callback,c,limit=1024) {
      const rows=targets.map(t=>({path:t.path,recursive:!!t.recursive,hidden:!!t.exclude?.hidden,exclude:t.exclude?.names??[]}));
      return convert(await send('watch',{targets:rows,limit},c),id=>{
        let active=true,timer;
        const check=async ()=>{
          const change=await send('changes',{id});
          if (active&&change.value.kind) {
            const {kind,paths,code}=change.value;
            if (kind==='failed') active=false;
            callback(kind==='failed'?{kind,error:{code}}:{kind,paths});
          }
          if (active) timer=setTimeout(check,25);
        };
        const watcher={mode:'polling',async stop(){
          active=false;
          clearTimeout(timer);
          watchers.delete(watcher);
          await send('stop',{id});
        }};
        watchers.add(watcher);
        timer=setTimeout(check,25);
        return watcher;
      });
    },
    async exec(input,options,ctx) {
      const text=typeof input==='string';
      const command={program:text?'':input[0]===shell?'sh':input[0]??'',args:text?[input]:input.slice(1),
        shell:text,cwd:options?.cwd??'.',timeout_ms:int((options?.timeout??60)*1000)};
      const start=await send('exec',{command},ctx);
      if (!start.ok) return start;
      const id=start.value;
      try {
        for (;;) {
          const sample=await send('poll',{id},ctx);
          if (!sample.ok) return sample;
          const data=sample.value;
          for (const stream of ['stdout','stderr']) if (data[stream])
            options?.onOutput?.(data[stream],ctx,{stream});
          if (!data.running) return result({exitCode:data.exit_code});
          if (!data.stdout&&!data.stderr) await delay(4);
        }
      } finally {await send('kill',{id});}
    },
  };
  try {await use(env);}
  finally {
    for (const w of watchers) await w.stop();
    child.stdin.end('\n');
    const [code]=await exited;
    assert.equal(code,0);
  }
}

export async function runExtra(binary,shell) {
  const root=await mkdtemp(join(tmpdir(),'hashish-env-'));
  const other=await mkdtemp(join(tmpdir(),'hashish-outside-'));
  try {
    await useVroom(binary,shell,root,async env=>{
      const data=Uint8Array.from({length:2621440},(_,i)=>(i*31)%251);
      await writeFile(join(root,'big.bin'),data);
      const reader=(await env.openBinaryReader('big.bin')).value;
      assert.deepEqual((await reader.read(0,data.length+10)).value,data);
      assert.deepEqual((await reader.read(1048573,7)).value,data.slice(1048573,1048580));
      await reader.close();
      await mkdir(join(root,'tree/a/b'),{recursive:true});
      const changes=[];
      const w=(await env.watch([{path:'tree',recursive:true}],c=>changes.push(c),undefined,3)).value;
      await mkdir(join(root,'tree/c'));
      for(let i=0;i<80&&!changes.some(c=>c.kind==='failed');i++) await delay(25);
      assert.deepEqual(changes.at(-1),{kind:'failed',error:{code:'invalid'}});
      await w.stop();
      assert.equal((await env.watch([{path:'tree',recursive:true}],()=>{},undefined,3)).error.code,'invalid');
      await writeFile(join(other,'private'),'outside');
      assert.equal((await env.readTextFile(join(other,'private'))).error.code,'invalid');
      assert.equal((await env.remove('.', {recursive:true})).error.code,'invalid');
      if(process.platform!=='win32'){
        await symlink(other,join(root,'foreign'));
        assert.equal((await env.readTextFile('foreign/private')).error.code,'invalid');
        assert.equal((await env.writeFile('foreign/private','overwrite')).error.code,'invalid');
      }
      await rename(join(root,'tree'),join(root,'gone'));
    });
    console.log('Large ranges, watch exhaustion, external changes and root confinement passed');
  } finally {await rm(root,{recursive:true,force:true});await rm(other,{recursive:true,force:true});}
}
