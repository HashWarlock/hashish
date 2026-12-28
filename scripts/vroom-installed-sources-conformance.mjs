// Run Pi's installed-source functions from the pinned Git objects. No
// package installation, Git transport, live credentials or plugin execution.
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
const publication=src('publication');
const original=file('test/plugin-sources/unshadowing.test');
const titles=Array.from(original.matchAll(/^\s*it\("([^"]+)"/gm),m=>m[1]);
assert.equal(titles.length,6);
const text=[
  'import {createHash} from "node:crypto"; import {dirname} from "node:path";',
  // These cases use only canonical Git HTTPS requests and unversioned npm
  // requests. The parser needs no semver, package manager or folder access.
  'const {parseSource,sourceKey,requestOf,sourceLabel,symlinkName}=(()=>{',
  part(src('source'),'export function parseSource','/** The names reserved').replace(/^export /gm,''),
  part(src('source'),'function refused(').replace(/^export /gm,''),
  'return {parseSource,sourceKey,requestOf,sourceLabel,symlinkName};})();',
  'export {parseSource,sourceKey,symlinkName};',
  part(src('records'),'export function artifactColumns'),
  through(file('src/api/v1/shared/plugin'),'function pluginNameMax(','function pluginNameMax('),
  part(file('src/api/v1/shared/plugin-manifest'),'export const MANIFEST_BOUNDS =','} as const;')+'} as const;',
  ...['quoted','reservedName'].map(fn=>through(file('src/plugin-manifest'),'export function '+fn+'(','function '+fn+'(')),
  through(file('src/plugin-selection'),'export function judgeFolders(','function verdictOf('),
  through(file('src/plugin-selection'),'const CHOSEN:','function lastPart('),
  part(src('candidates'),'export function judgeCandidates('),
  'export {candidateOf};',
  part(src('effective'),'export function effectiveSources'),
  part(publication,'async function followWithout(','/** The source a change'),
  part(publication,'function planned(','/**\n * The drop'),
  part(publication,'export function flipFailedRecord(','/** The app row'),
  part(src('start'),'export function startupRecord('),
  part(file('src/api/v1/shared/plugin-state'),'const SHORT_COMMIT','\n}\n')+'\n}',
  // Only the availability of a link and the publication clock come from
  // this runner. The plans, artifact equality and recovery rows come from Pi.
  'const epochNow=()=>1; const wholeAt=async(_,copy)=>copy; export {followWithout};',
].join('\n');
const js=stripTypeScriptTypes(text);
assert.doesNotMatch(js.slice(js.indexOf('\n')),/^\s*import\b/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const url='https://forge.test/team/release';
const request='git:'+url;
const spec=pi.parseSource(request,undefined);
const source=pi.sourceKey(spec);
const artifact=n=>({kind:'git',url,commit:String(n).repeat(40),ref:{kind:'head'}});
const app={source,request,artifactKind:'git',url,refKind:'head',commit:artifact(1).commit};
const layers=['none','app','file','admin'];
const mkRecord=(prior,exact,target=false)=>({
  source,request,layer:layers[prior],revision:7,copy:'current',runningRequest:request,
  ...pi.runningColumns(artifact(exact?1:2)),...pi.targetColumns(target?artifact(1):undefined),
  pending:'none',
});
function view(mask,record,complete,admitted) {
  const result=pi.effectiveSources({admin:mask&4?[spec]:[],admits:()=>admitted},
    mask&2?{kind:'read',file:'/example/pi.json',entries:[request],places:new Map(),generation:1}:
      {kind:'absent',generation:2},mask&1?[app]:[],record?[record]:[],
    {complete:()=>complete},'/copies','/home');
  return result.sources[0];
}
const matrix=[];
for(let mask=0;mask<8;mask++) for(let prior=0;prior<4;prior++) for(let flags=0;flags<16;flags++) {
  const before=prior?mkRecord(prior,!!(flags&1),!!(flags&2)):undefined;
  const value=view(mask,before,!!(flags&4),!!(flags&8));
  matrix.push(value?[value.layer,value.shadows.join(','),value.origin,value.admitted,value.case,
    value.wanted?.commit[0]??'-',value.admitted&&!!value.mayRun].join('|'):'dropped');
}

// Replay the six upstream server cases at their source publication boundary.
// Missing copies, a failed dependency install and a failed candidate
// check all reach the same unstaged stop after the file drops its key.
const cases=[];
for(let i=0;i<titles.length;i++) {
  const before=mkRecord(2,i===0);
  const start=view(1,before,true,true);
  const each={label:source,source,link:start.link};
  let planned;
  if (i===5) {
    const staged={artifact:artifact(1),request,copy:'back'};
    planned={action:{kind:'set'},before,record:{row:pi.installedRecord(source,'app',staged,before,1)}};
  } else {
    planned=await pi.followWithout(each,start,before,false,{copies:'/copies'});
    assert.equal(planned.kind,'planned');
  }
  let row=planned.record.row;
  if (i>=4) row=pi.flipFailedRecord(planned,row,'failed');
  const pending=row.pending;
  const interrupted=view(1,row,true,true);
  if (i===4) row=pi.startupRecord(row,{kind:'supersede',source});
  if (i===5) row=pi.startupRecord(row,{kind:'recover',source});
  const after=view(1,row,true,true);
  cases.push({name:titles[i],pending,interim:interrupted.case,layer:after.layer,state:after.case,
    wanted:after.wanted?.commit??'',running:after.mayRun?.commit??''});
}
const repositories=[source,'npm:@sample/release','npm:some.name__v2','git:forge.test/team/'+'b'.repeat(44)];
// The unchanged candidates go into today's projection. Replacements
// are judged as a single batch, including collisions between newcomers.
const claims=[];
for (const a of ['','sample.alpha','sample.beta']) {
  for (const b of ['','sample.alpha','sample.beta']) {
    for (const held of [false,true]) {
      const change=(link,name)=>({link,origin:'installed',plugins:name?[{
        plugin:{name:link+'/main',layout:'folder',dir:link},manifest:{name},
      }]:[]});
      const stable=change('held','sample.alpha');
      const today=held?[pi.candidateOf(stable.plugins[0],'installed','/copies')]:[];
      const refused=pi.judgeCandidates([change('a',a),change('b',b)],today,'/copies',()=>[]);
      claims.push({a,b,held,refused:[...refused.keys()].sort()});
    }
  }
}
const fixture={revision,matrix,cases,claims,repositories:repositories.map(key=>[key,pi.symlinkName(key)])};
const output=JSON.stringify(fixture,null,2)+'\n';
const target=new URL('../hashish/internal/roomplugins/testdata/installed.json',import.meta.url);
if(mode==='--write') writeFileSync(target,output);
else assert.equal(readFileSync(target,'utf8').replaceAll('\r\n','\n'),output);
console.log('Matched',matrix.length,'selection projections,',claims.length,'candidate batches,',cases.length,'publication scenarios and',repositories.length,'repository names');
