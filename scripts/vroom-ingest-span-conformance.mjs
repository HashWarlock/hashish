// Drive the real Chord span callbacks with deterministic wall and monotonic clocks.
// Promise gates let test steps end a child before or after its parent.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-ingest-span-conformance.mjs <pi-repo> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
}).trimEnd();
assert.equal(git('cat-file','-t',revision),'commit');
assert.equal(git('rev-parse','--verify',revision+':packages/chord'),projects['packages/chord'].tree);
const source=path=>git('cat-file','blob',revision+':packages/'+path+'.ts');
const memory=source('telemetry/src/memory');
const clockStart=memory.indexOf('const TOLERANCE_MS'),clockEnd=memory.indexOf('// Identity survives settlement');
assert(clockStart>0 && clockEnd>clockStart);
const js=stripTypeScriptTypes([
  source('telemetry/src/noop'),memory.slice(clockStart,clockEnd),
  source('chord/src/telemetry-ingest/recorder'),
].join('\n'),{mode:'strip'}).replace(/^import \{[^}]+\} from "[^"]+";/gm,'').replace(/^export /gm,'');
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*(?:import|export)\s/m);
const origin=1000000;
let mono=0,wall=origin;
const Recorder=new Function('Date','performance','"use strict";\n'+js+'\nreturn TelemetryRecorder;')(
  {now:()=>wall},{timeOrigin:origin,now:()=>mono});
const capacity=2, scope={page:'early',worker:'worker:test'};
const recorders={page:new Recorder(()=>scope.page,capacity),worker:new Recorder(()=>scope.worker,capacity)};
const contexts={},gates={},steps=[];
let starts=0,takes=0;
async function step(action) {
  mono=action.tick??mono+0.123456;
  wall=action.wall??(origin+Math.trunc(mono));
  const recorder=recorders[action.owner??'page'];
  const context=contexts[action.ref];
  let result=null;
  switch(action.op) {
    case 'extract': contexts[action.ref]=recorder.extract(action.carrier); break;
    case 'start': {
      starts++;
      if (action.scope) scope[action.owner??'page']=action.scope;
      const parent=action.parent?contexts[action.parent]:recorder;
      const gate=Promise.withResolvers();
      const options=structuredClone(action.options??{});
      const links=action.links?.map(link=>({context:contexts[link.to],attributes:link.attrs}));
      const finished=parent.startSpan({name:action.ref,...options,links},span=>{
        contexts[action.ref]=span;
        return gate.promise;
      });
      gates[action.ref]={gate,finished};
      // The recorder must detach array attributes at start.
      if (options.attributes?.labels) options.attributes.labels[0]='changed';
      break;
    }
    case 'attributes': context.setAttributes(action.attrs); break;
    case 'link': context.addLink({context:contexts[action.to],attributes:action.attrs}); break;
    case 'event': context.addEvent(action.name,action.attrs); break;
    case 'status': context.setStatus(action.value); break;
    case 'finish': {
      const {gate,finished}=gates[action.ref];
      delete gates[action.ref];
      if (action.failure) {
        const value=action.failure.name?Object.assign(new Error(),action.failure):'no details';
        gate.reject(value);
        await assert.rejects(finished,e=>e===value);
      } else {
        gate.resolve('complete');
        assert.equal(await finished,'complete');
      }
      break;
    }
    case 'inject': break;
    case 'take': result=recorder.take(true);takes++;break;
    case 'release': recorder.release();break;
    case 'stop': recorder.stop('keep');break;
    default: throw Error('Unknown operation');
  }
  if (action.ref) result=recorder.inject(contexts[action.ref])??null;
  const state=Object.values(recorders).map(r=>[r.queuedSpans,r.droppedSpans,r.stopped]);
  steps.push({action,mono,wall,result,state});
}
const carrier={'pi-sqlite-span':'remote:8','pi-sqlite-trace':'remote:2'};
const error={name:'FixtureError',message:'Synthetic failure'};
for (const action of [
  {op:'extract',ref:'missing'},
  {op:'extract',ref:'alien',carrier:{'pi-memory-scope':'other'}},
  {op:'extract',ref:'partial',carrier:{'pi-sqlite-span':'remote:1'}},
  {op:'extract',ref:'wrong',carrier:{...carrier,'pi-sqlite-trace':8}},
  {op:'extract',ref:'remote',carrier:{...carrier,ignore:'other'}},
  {op:'start',ref:'root',scope:'browser:view',parent:'wrong',options:{attributes:{labels:['first','second'],phase:'before'}}},
  {op:'start',ref:'child',parent:'root',scope:'late',options:{attributes:{labels:['original','copy'],phase:'before'}},
    links:[{to:'remote',attrs:{order:1}},{to:'alien'}]},
  {op:'attributes',ref:'child',attrs:{phase:'after',value:0}},
  {op:'event',ref:'child',name:'ready',attrs:{attempts:[1,2]}},
  {op:'attributes',ref:'root',attrs:{phase:'after',active:true}},
  {op:'link',ref:'root',to:'child',attrs:{source:'local'}},
  {op:'event',ref:'root',name:'dispatch',attrs:{size:4}},
  {op:'take'},{op:'release'},
  {op:'status',ref:'child',value:{status:'ok'}},
  {op:'finish',ref:'child',failure:error},
  {op:'inject',ref:'child',owner:'worker'},
  {op:'event',ref:'child',name:'late',attrs:{}},
  {op:'start',ref:'inert',parent:'child'},
  {op:'finish',ref:'inert'},
  {op:'start',ref:'fork',parent:'remote',scope:'another'},
  {op:'finish',ref:'fork',failure:{}},
  {op:'take'},
  {op:'finish',ref:'root'},
  {op:'release'},
  {op:'start',ref:'trace',owner:'worker',links:[{to:'root'},{to:'wrong'}]},
  {op:'link',ref:'trace',to:'remote'},
  {op:'finish',ref:'trace',failure:error},
  {op:'take',owner:'worker'},{op:'release',owner:'worker'},
  {op:'start',ref:'parent',tick:10,wall:origin+20},
  {op:'start',ref:'orphan',parent:'parent',tick:11,wall:origin+22},
  {op:'status',ref:'parent',value:{status:'error',error}},
  {op:'finish',ref:'parent'},
  {op:'event',ref:'orphan',name:'alive',attrs:{}},
  {op:'finish',ref:'orphan'},
  {op:'take'},{op:'release'},
  {op:'start',ref:'open',tick:30.125,wall:origin-200},
  {op:'stop'},
  {op:'finish',ref:'open'},
  {op:'start',ref:'stopped'},
  {op:'finish',ref:'stopped'},
  {op:'take'},
  {op:'extract',owner:'worker',ref:'resumed',carrier:{'pi-sqlite-span':'browser:view:1','pi-sqlite-trace':'browser:view:1'}},
  {op:'start',ref:'continuation',owner:'worker',parent:'resumed'},
  {op:'finish',ref:'continuation'},
  {op:'take',owner:'worker'},
]) await step(action);
assert.deepEqual(Object.keys(gates),[]);
const path=new URL('../hashish/internal/telemetry/testdata/pi-ingest-span.json',import.meta.url);
const text=JSON.stringify({revision,origin,capacity,steps},null,2)+'\n';
if (mode==='--write') writeFileSync(path,text);
else assert.equal(readFileSync(path,'utf8'),text,'Ingest span fixture changed');
console.log(JSON.stringify({steps:steps.length,starts,takes}));
