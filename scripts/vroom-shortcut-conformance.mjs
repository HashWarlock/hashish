// Only pinned, pure key modules and synthetic presses are used here.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+name+'.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function execute(names,scope,answer='undefined'){
  const js=stripTypeScriptTypes(names.map(source).join('\n').replace(/^import [^;]+;/gm,'').replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(scope),'"use strict";\n'+js+'\nreturn '+answer+';')(...Object.values(scope));
}
const pi=execute(['src/api/v1/shared/key-names','src/api/v1/web/key-events',
  'src/api/v1/web/key-bindings','plugins/commands/recording'],{},
  '{parseKey,isPlainStep,keyLabel,isModifierKey,stepParts,pressedIndexKeys,pressedStep,pressedOf,stepMatches,'+
  'stepIndexKey,recordPress,EMPTY_RECORDING,bindingsOf}');
const data={revision,tests:[],names:[],presses:[],layers:[]};
const texts=new Set();
const scope={...pi,assert,describe:(_name,fn)=>fn(),it:(name,fn)=>{fn();data.tests.push(name);},
  parseKey(text){texts.add(text);return pi.parseKey(text);}};
for(const name of ['test/key-names','test/key-events','plugins/commands/test/recording'])execute([name+'.test'],scope);
for(const input of ['','mod+k  mod+s','mod+shift+T','mod+shift+T f12','Mod+F13','mod+k s x','ctrl+[Code-01]',
  'alt+;','mod+shift+super+ctrl+alt+pageDown','\ufeffk\u00a0S','[KeyZ]','shift+[IntlBackslash]','mod+mod+k',
  'mod+','alt+0','[KeyA] s','mod+[keyQ]','f01','mod+up','mod+right','mod+down','mod+left'])texts.add(input);
for(const input of texts){
  const k=pi.parseKey(input);
  data.names.push({input,text:k.text??'',mac:k.steps?pi.keyLabel(k.steps,true):'',
    other:k.steps?pi.keyLabel(k.steps,false):''});
}
const events=[
  ['k','KeyK','M'],['K','KeyK','C'],['s','KeyS',''],['Escape','Escape',''],['Enter','Enter',''],
  ['Enter','Enter','S'],['Tab','Tab','S'],['Meta','MetaLeft','M'],['AltGraph','AltRight','CA'],
  ['F1','F1',''],['F12','F12',''],['F13','F13',''],['z','KeyY','C'],['ж','KeyX','C'],
  ['†','KeyT','A'],['+','Equal','CS'],['+','NumpadAdd','C'],['-','NumpadSubtract','A'],
  ['!','Digit1','S'],['ArrowLeft','ArrowLeft','MS'],[' ','Space','CA'],['Unidentified','IntlBackslash','C'],
  ['n','KeyN','I'],['Escape','Escape','M'],['/','Slash','MCSA'],['PageDown','PageDown','CS']
];
const event=(key,code,m)=>({key,code,metaKey:m.includes('M'),ctrlKey:m.includes('C'),altKey:m.includes('A'),
  shiftKey:m.includes('S'),isComposing:m.includes('I')});
for(const apple of [false,true])for(const elapsed of [-1,1000,1001])for(const [key,code,held] of events){
  const first=elapsed<0?pi.EMPTY_RECORDING:pi.recordPress(pi.EMPTY_RECORDING,event('k','KeyK',apple?'M':'C'),apple,10).recording;
  const e=event(key,code,held);
  const r=pi.recordPress(first,e,apple,elapsed+10);
  data.presses.push({key,code,held,apple,elapsed,kind:r.kind,text:r.recording?.text??'',pending:!!r.recording?.first});
}
const commands={split:['mod+k','mod+shift+t'],move:['mod+k m','shift+mod+left','bad-key'],open:['mod+[KeyO]'],empty:[]};
const changes={
 admin:{split:{add:['mod+alt+t'],remove:['shift+mod+t']},move:{add:['mod+alt+m']}},
 pi:{open:{add:['mod+k']},move:{remove:['mod+k m']},split:{add:['mod+k','mod+F2']}},
 person:{open:{add:['mod+k p'],remove:['mod+[KeyO]']},empty:{add:['mod+shift+k']},move:{add:['mod+shift+left']}}
};
for(const apple of [false,true])for(const variant of ['defaults','admin','pi','person','invalid','replace','reset']){
  const rules=structuredClone(changes);
  if(variant==='defaults')rules.admin={};
  if(['defaults','admin'].includes(variant))rules.pi={};
  if(['defaults','admin','pi'].includes(variant))rules.person={};
  if(variant==='invalid')rules.person={split:{remove:['mod+k'],add:['f4','super+?']},open:{remove:['bad-key']},ghost:{add:['xyz']}};
  if(variant==='replace')rules.person={split:{remove:['mod+k'],add:['MoD+K']},open:{add:['mod+[KeyK]']}};
  if(variant==='reset')rules.person={move:{remove:['mod+shift+left','mod+alt+m']}};
  const b=pi.bindingsOf(new Map(Object.entries(commands).map(([id,keys])=>[id,{value:{keys}}])),
    Object.fromEntries(Object.entries(rules).map(([k,v])=>[k,new Map(Object.entries(v))])),apple);
  const keys=[...b.byFirstStep.values()].flat().sort((a,c)=>a.order-c.order)
    .map(({bound:k})=>[k.command,k.layer,k.text,pi.keyLabel(k.steps,apple)]);
  data.layers.push({apple,commands,rules,keys,problems:b.problems.map(p=>[p.command,p.layer])});
}
const file=new URL('../hashish/internal/roomregistry/testdata/pi-shortcuts.json',import.meta.url);
const output=JSON.stringify(data,null,2)+'\n';
if(mode==='--write')writeFileSync(file,output);
else assert.equal(readFileSync(file,'utf8'),output,'Key fixture differs');
console.log(data.tests.length,'Pi tests,',data.names.length,'key names,',data.presses.length,'presses,',
  data.layers.length,'binding tables');
