// Run Chord's pinned wrapper, browser registration and module evaluator
// against local test programs. The host supplies a minimal DOM stand-in.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':packages/chord';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
const ts=path=>git('cat-file','blob',root+'/src/'+path+'.ts');
const js=stripTypeScriptTypes(ts('surfaces/registered')+'\n'+
  ts('web/scripts').replace('import { REGISTER } from "../surfaces/index.ts";',''));
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const browser=new pi.PageScripts();
const name='vroom.components';
const hash=s=>createHash('sha256').update(s);
const source=readFileSync(new URL('../hashish/internal/canvas/components.js',import.meta.url),'utf8').replaceAll('\r\n','\n');
const bodies=[source,source.trimEnd()+'\n//# sourceMappingURL=components.js.map',
  '(function(require,module) {module.exports={default:{setup(slot){slot.action("components")}}}})',
  '(function(require,module,exports){const a=require("@hashish/vroom/map");const b=require("@hashish/vroom/map");if(a!==b||!b.__esModule)throw Error();exports.default=b.defineFacet(slot=>slot.action("components"))})',
  '(function(require){require("fs")})',
  '(function(require){require("constructor")})',
  '(function(require){require("__proto__")})',
  '(function(){throw Error("facet")})',
  '(function(){})',
  '(function(require,module){module.exports=null})',
  '(function(require,module,exports){exports.default={setup:1}})',
  '(function(require,module,exports){exports.default={setup(){throw Error("setup")}}})',
];
const modules={'@hashish/vroom/map':{[Symbol.toStringTag]:'Module',defineFacet:setup=>({setup})}};
const cases=[];
async function replay(label,source,change='') {
  const digest='sha256:'+hash(source).digest('hex');
  const url='/facets/'+name+'/'+digest.slice(7)+'.js';
  const entry={name,digest,url};
  const wrapper=pi.registeredSource(name,digest,source);
  const actual=change==='name'?pi.registeredSource('other.map',digest,source):
    change==='digest'?pi.registeredSource(name,'sha256:'+'0'.repeat(64),source):
    change==='missing'?'void 0;\n':wrapper;
  const integrity='sha256-'+hash(actual).digest('base64');
  const element=new EventTarget();
  let removed=0;
  element.remove=()=>{ removed++; };
  globalThis.document={createElement:tag=>{assert.equal(tag,'script');return element;},
    head:{append(item){assert.equal(item,element);assert.equal(item.src,url);}}};
  const promise=browser.fetch(entry);
  if (change!=='error') Function(pi.REGISTER,actual)(globalThis[pi.REGISTER]);
  element.dispatchEvent(new Event(change==='error'?'error':'load'));
  const script=await promise.catch(()=>null);
  assert.equal(removed,1);
  let phase='registration';
  let accepted=false;
  try {
    if (script) {
      phase='evaluate';
      const facet=pi.evaluateRegistered(script,modules);
      phase='setup';
      let action;
      facet.setup({action:value=>{action=value;}});
      assert.equal(action,'components');
      phase='mounted';
      accepted=true;
    }
  } catch (error) {
    if (error instanceof assert.AssertionError) throw error;
  }
  cases.push({label,source,wrapper,actual,entry:{...entry,integrity},phase,accepted});
}
for (const [i,body] of bodies.entries()) await replay([
  'embedded','sourcemap','module','interop','unknown','inherited','prototype','throw','missing_export',
  'null_export','invalid_setup','throw_setup'][i],body);
for (const change of ['name','digest','missing','error']) await replay(change,source,change);
assert.deepEqual(cases.filter(c=>c.accepted).map(c=>c.label),['embedded','sourcemap','module','interop']);
assert.equal(cases.filter(c=>c.phase==='registration').length,4);
const target=new URL('../hashish/internal/chord/testdata/pi-registered.json',import.meta.url);
const out=JSON.stringify({revision,cases},null,2)+'\n';
if (mode==='--write') writeFileSync(target,out);
else assert.equal(readFileSync(target,'utf8').replaceAll('\r\n','\n'),out);
console.log(cases.length,'registered script cases,',cases.filter(c=>c.accepted).length,'mounted,',
  cases.filter(c=>!c.accepted).length,'refused');
