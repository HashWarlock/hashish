// Compare public fingerprints only. Fixture blobs contain deterministic,
// synthetic public data. No real identities, credentials or network calls.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
assert.equal(git('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const file=git('cat-file','blob',tree+'/plugins/ssh/fingerprint.ts');
const start=file.indexOf('function fingerprintOf(');
assert.ok(start>0);
const fingerprintOf=Function('createHash',stripTypeScriptTypes(file.slice(start))+'\nreturn fingerprintOf')(createHash);
function field(bytes) {
  const length=Buffer.alloc(4);
  length.writeUInt32BE(bytes.length);
  return Buffer.concat([length,Buffer.from(bytes)]);
}
const rows=[];
for(const n of [0,1,2,16,32,127,128,254,255]) {
  const bytes=Buffer.concat([field('ssh-ed25519'),field(Buffer.alloc(32,n))]);
  const key='ssh-ed25519 '+bytes.toString('base64');
  rows.push({key,fingerprint:fingerprintOf(key).fingerprint});
}
const expected=JSON.stringify({revision,rows},null,2)+'\n';
const out=new URL('../hashish/internal/roomssh/testdata/pi-ssh-hosts.json',import.meta.url);
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected);
console.log('Vroom SSH host fingerprints',rows.length);
