// All product logic runs in V. Run the pinned control callbacks against
// a local host, with no live user, service restart or remote operations.
import {execFileSync} from 'node:child_process';
import {mkdtemp,realpath,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {save} from './lib-pinned-roam.mjs';
import {switchCases} from './lib-pinned-switches.mjs';
import {ownerCases} from './lib-pinned-owner.mjs';

const root=await realpath(await mkdtemp(join(tmpdir(),'vroom-owner-')));
const exe=process.env.HASHISH_OWNER_DRIVER??join(root,process.platform==='win32'?'driver.exe':'driver');
try{
  if(!process.env.HASHISH_OWNER_DRIVER){
    execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
      ['-cc','gcc','-cflags','-pipe','-o',exe,'hashish/internal/roomplugins/owner_bridge_test.v'],{stdio:'inherit'});
  }
  const owners=await ownerCases(exe,root);
  const switches=await switchCases(exe,root);
  save('internal/roomplugins/testdata/pi-owner-panel.json',{owners,switches});
}finally{await rm(root,{recursive:true,force:true})}
