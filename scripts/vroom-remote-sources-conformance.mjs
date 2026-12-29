// Run the resolution logic from the pinned tree. The transport only returns supplied metadata.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const file=path=>git('cat-file','blob',tree+'/'+path+'.ts');
const src=name=>file('src/plugin-sources/'+name);
function part(text,begin,end) {
  const i=text.indexOf(begin),j=end?text.indexOf(end,i+begin.length):text.length;
  assert.ok(i>=0 && j>i,begin);
  return text.slice(i,j);
}
function through(text,begin,final) {
  const from=text.indexOf(begin),mark=text.indexOf(final,from),end=text.indexOf('\n}',mark);
  assert.ok(from>=0&&mark>=from&&end>mark);
  return text.slice(from,end+2);
}

import {dirname,resolve} from 'node:path';
import {createRequire} from 'node:module';
import {existsSync} from 'node:fs';
const npm=['../lib/node_modules/npm/package.json','node_modules/npm/package.json']
  .map(s=>resolve(dirname(process.execPath),s)).find(path=>existsSync(path));
assert.ok(npm,'Use the Node 24 distribution with bundled npm.');
const req=createRequire(npm);
const semver=req('semver');
assert.equal(semver.major(req('semver/package.json').version),7);
const source=src('source'),staging=src('staging');
const code=[
  part(source,'export function parseSource','/** The names reserved'),
  part(source,'function refused('),
  part(src('versions'),'export const PI_ROAM_PACKAGE'),
  part(src('registry'),'const ANSWER_MAX ='),
  through(staging,'async function resolveNpm(','async function resolveNpm('),
  through(staging,'async function resolveGit(','async function resolveGit('),
].join('\n').replace(/^export /gm,'');
const js=stripTypeScriptTypes(code);
assert.doesNotMatch(js,/^\s*import\b/m);
class Refusal extends Error {}
class CommandFailed extends Error {}
let response,commands;
async function runCommand(cmd,argv){
  commands.push([cmd,...argv]);
  if(response===null) throw new CommandFailed('registry unavailable');
  return response;
}
const pi=Function('semver','runCommand','Refusal','CommandFailed','METADATA_MS',
  '"use strict";\n'+js+'\nreturn {parseSource,sourceKey,requestOf,resolveNpm,resolveGit,gitAddress};'
)(semver,runCommand,Refusal,CommandFailed,30000);
const cases=[];
async function check(input,reply,host='1.12.5'){
  commands=[];
  response=reply;
  const spec=pi.parseSource(input,undefined);
  const out={input,reply:reply??'',inaccessible:reply===null,host,status:'ok',origin:'',request:'',artifact:'',args:[]};
  const at={pi:{version:host,copies:'/copies'},context:{}};
  if(spec.kind==='refused') out.status='invalid';
  else {
    out.origin=pi.sourceKey(spec);
    out.request=pi.requestOf(spec);
    try{
      if(spec.kind==='npm'){
        const version=spec.want.kind==='version'?spec.want.version:await pi.resolveNpm(at,spec,[]);
        out.artifact=JSON.stringify({kind:'npm',name:spec.name,version});
      } else {
        out.artifact=JSON.stringify(await pi.resolveGit(pi.gitAddress(spec),spec.want,at));
      }
    }catch(e){
      if(e instanceof CommandFailed) out.status='failed';
      else if(e instanceof Refusal) out.status=e.message.includes('both a branch')?'ambiguous':
        e.message.includes('needs Pi Roam')?'incompatible':'missing';
      else throw e;
    }
  }
  assert.ok(commands.length<=1);
  out.args=commands[0]??[];
  cases.push(out);
}
const offer=(version,range,name='billing')=>({name,version,...(range===undefined?{}:{
  peerDependencies:{'@earendil-works/pi-roam':range}
})});
const rows=[offer('1.9.0','^2.0.0'),offer('1.8.0','^1.12.0'),offer('2.0.0'),offer('1.0.0'),offer('1.9.1-beta.2')];
for(const want of ['^1.0.0','~1.8.0','1.x','*','x','X','^3.0.0','>=1.0.0 <2.0.0',
  '1.0.0 || 1.8.x','1.9.0','1.9.1-beta.2']) await check('npm:billing@'+want,JSON.stringify(rows));
for(const host of ['1.12.5','1.13.0-beta.2','2.0.0','1.11.9'])
  await check('npm:billing@^1.0.0',JSON.stringify(rows.slice(0,2)),host);
for(const val of [offer('1.2.3'),[],{},null,offer('1.2.3',undefined,'wrong'),offer('bad'),
  [offer('1.0.0'),offer('2.0.0',undefined,'other')],offer('1.0.0','invalid'),offer('1.0.0',42)])
  await check('npm:billing',JSON.stringify(val));
await check('npm:billing@latest',JSON.stringify(offer('1.2.3')));
await check('npm:@team/billing@next',JSON.stringify(offer('3.0.0-beta.2',undefined,'@team/billing')));
await check('npm:billing',null);
await check('npm:billing','{');
const base='git:Forge.test/team/billing.git';
const line=(c,name)=>c.repeat(40)+'\t'+name+'\n';
const details=line('a','HEAD')+line('b','refs/heads/next')+line('c','refs/tags/v1')+
  line('d','refs/tags/v1^{}')+line('e','refs/tags/release')+line('f','refs/heads/release')+
  line('1','refs/heads/path/next')+line('2','refs/heads/other/refs/tags/missing');
for(const ref of ['','@HEAD','@heads/next','@next','@v1','@tags/v1','@release','@tags/release','@heads/release',
  '@missing','@tags/missing','@heads/missing','@deadbeef','@path/next','@'+'A'.repeat(40)])
  await check(base+ref,details);
await check('https://forge.test/team/billing@next',details);
await check(base,'');
await check(base,null);
await check(base+'@tags/v1',line('c','refs/tags/v1'));
for(const invalid of ['npm:Bad','npm:billing@--help','git:forge.test/team/app@../bad','git:http://forge.test/team/repo'])
  await check(invalid,'');
const bytes=JSON.stringify({revision,cases},null,2)+'\n';
const target=new URL('../hashish/internal/roomplugins/testdata/pi-remote-sources.json',import.meta.url);
if(mode==='--write') writeFileSync(target,bytes);
else assert.equal(readFileSync(target,'utf8'),bytes);
console.log('Vroom remote source comparisons',cases.length,'including',cases.filter(c=>c.status==='ok').length,'resolved candidates');
