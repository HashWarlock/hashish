// Pinned assertions, a local session and compiled V control workers only.
import {execFileSync} from 'node:child_process';
import {mkdir,mkdtemp,realpath,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {contestedApply} from './lib-pinned-agent-runtime.mjs';
import {agentBrowser} from './lib-pinned-agent-browser.mjs';
import {save} from './lib-pinned-roam.mjs';
import {runAgentSuite} from './lib-pinned-agent-session.mjs';

const root=await realpath(await mkdtemp(join(tmpdir(),'vroom-agent-control-')));
const exe=process.env.HASHISH_AGENT_DRIVER??join(root,process.platform==='win32'?'agent.exe':'agent');
try{
  if(!process.env.HASHISH_AGENT_DRIVER)execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
    ['-cc','gcc','-cflags','-pipe','-o',exe,'hashish/internal/roomplugins/agent_bridge_test.v'],{stdio:'inherit'});
  const cases=[];
  for(const replacing of [false,true]){
    const dir=join(root,replacing?'apply':'calls');
    await mkdir(dir,{mode:0o700});
    cases.push(...await runAgentSuite(exe,dir,replacing));
  }
  const shared=join(root,'shared');
  await mkdir(shared,{mode:0o700});
  await contestedApply(exe,shared);
  const sessions=await agentBrowser(exe,root);
  save('internal/roomplugins/testdata/pi-agent-control.json',{cases,sessions});
  console.log('Passed',cases.length,'agent callbacks with',cases.flatMap(c=>c.calls).length,
    'calls, one terminated worker and one released apply object');
}finally{await rm(root,{recursive:true,force:true})}
