// Operator-supplied provenance keys only. No package downloads or plugin
// execution. The only paths the pinned pattern compiler reads are fixtures.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdirSync,mkdtempSync,readFileSync,realpathSync,rmSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {join} from 'node:path';
import {tmpdir} from 'node:os';

const [repo,mode]=process.argv.slice(2);
if(!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-source-admission-conformance.mjs <pi-repository> --check|--write');
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const read=file=>git('cat-file','blob',tree+'/src/'+file+'.ts');
function part(text,start,end){
  const i=text.indexOf(start),j=text.indexOf(end,i+start.length);
  assert.ok(i>=0&&j>i,start);
  return text.slice(i,j);
}
const policy=read('plugin-policy');
const admission=read('source-admission');
const ts=[
  'import {realpath,stat} from "node:fs/promises"; import {isAbsolute} from "node:path";',
  read('api/v1/shared/full-paths'),
  part(read('api/v1/shared/config-layer'),'export function configSourceText','/**'),
  part(policy,'export function admitsSource','/**'),
  part(policy,'const ADMITTED =','\n'),
  part(policy,'async function realFolder','/**\n * Why the folder'),
  part(policy,'const NPM_PART =','/** The source that set'),
  part(read('plugin-sources/source'),'const RESERVED =','/**\n * ').replaceAll('RESERVED','SOURCE_RESERVED'),
  admission.slice(admission.indexOf('const NO_LINKS:')),
  'export { compilePattern };',
].join('\n');
const js=stripTypeScriptTypes(ts,{mode:'strip'});
assert.doesNotMatch(js.slice(js.indexOf('\n')),/^\s*import\b/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-origin-')));
const origin={kind:'file',path:'policy.json'};
const sources=[
  'npm:polls','npm:poll','npm:wheels','npm:@acme/polls','npm:@other/polls','npm:@acme2/test',
  'npm:@acme/release','npm:@team-a/a.b','npm:@team-b/ab','git:forge.test/team/app',
  'git:forge.test:8443/team/app','git:forge.test/team/app/dev','git:forge.test/team-two/app',
  'git:forge.test:2222/tools','git:forge.test/tools','git:other.test/team/app','git:forge.test/Team/App',
  'dir:plugins','dir:plugins/release','dir:plugins2',
];
const rules=[null,[],['npm:@acme/*','npm:polls'],['npm:*'],['npm:@team-*/a.*'],
  ['npm:@*/*ll*'],['git:Forge.Test/team/*'],['git:forge.test:2222/tools'],
  ['git:forge.test:*/*'],['git:forge.test/*/*/*'],['dir:plugins'],
  ['dir:plugins/release','git:forge.test:8443/team/*','npm:@acme/re*se']];
const place=value=>value.startsWith('dir:')?'dir:'+join(root,value.slice(4)):value;
const cases=[];
try{
  for(const d of ['plugins','plugins/release','plugins2'])mkdirSync(join(root,d));
  for(const list of rules){
    const patterns=await Promise.all((list??[]).map(r=>pi.compilePattern({
      [r.startsWith('dir:')?'folder':r.slice(0,3)]:place(r).slice(4),
    })));
    const invalid=patterns.some(p=>p.kind==='refused');
    for(const own of [true,false]){
      const input={ownFolder:{on:own,origin},allowSources:list===null?undefined:{patterns,origin}};
      const decisions=sources.map(raw=>{
        if(invalid)return false;
        const source=place(raw);
        const admitted=pi.admitsSource(input,source).kind==='admitted';
        const chosen={candidate:{plugin:{name:'ext.release'}},verdict:{kind:'chosen'}};
        const [verdict]=pi.admittedVerdicts([chosen],{linkedOf:()=>({source,admitted})},input,new Set());
        assert.equal(admitted,verdict.verdict.kind==='chosen');
        return admitted;
      });
      cases.push({own,listed:list!==null,rules:list??[],decisions});
    }
  }
}finally{rmSync(root,{recursive:true,force:true});}
const file=new URL('../hashish/internal/pluginworker/testdata/origins.json',import.meta.url);
const data=JSON.stringify({revision,sources,cases})+'\n';
if(mode==='--check')assert.equal(readFileSync(file,'utf8'),data);
else writeFileSync(file,data);
console.log('Roam plugin origins',cases.length*sources.length,'policy decisions');
