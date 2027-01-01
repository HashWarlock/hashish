// Exercise the pinned Coding app's route and dialog suites. Substitute
// identity branding and the two string checks declared in the pinned
// schemas. No browser, renderer, registry or session service is required.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const coding = name=>source('plugins/coding/'+name+'.ts');
const plugin=prefix=>({app:name=>prefix+'.'+name,view:name=>prefix+'.'+name});
const CodingApp=evaluate(coding('plugin'),{plugin},'CodingApp');
const str=options=>options??{};
function schema(path,key){
  const line=source(path).split('\n').find(x=>x.startsWith('export const '+key+' = str<'));
  assert.ok(line,key);
  return evaluate(line,{str},key);
}
const WorkspaceId=schema('src/api/v1/shared/ids.ts','WorkspaceId');
const ConversationKey=schema('plugins/harness/contract.ts','ConversationKey');
assert.deepEqual(WorkspaceId,{});
assert.deepEqual(ConversationKey,{max:20,pattern:'^[1-9][0-9]*$'});
function checkValue(s,v) {
  if(typeof v!=='string'||(s.max!==undefined&&[...v].length>s.max)||(s.pattern&&!new RegExp(s.pattern).test(v)))return 'invalid';
}
const routes=evaluate(coding('app-route'),{CodingApp,WorkspaceId,ConversationKey,checkValue},
  '({MAIN,SETTINGS,codingRoute,addressedMessage})');
const {closeOf}=evaluate(coding('open-dialog'),{},'({closeOf})');
const ids=Object.fromEntries(['conversation','entry','session','workspace','thing'].map(key=>[key,x=>x]));
const pieces=[],reveal=[],dialogs=[];
let tests=0;
function parse(piece){
  const parsed=routes.codingRoute.parse(piece);
  pieces.push({piece,valid:!!parsed,...parsed,formatted:parsed?routes.codingRoute.format(parsed.value):[]});
  return parsed;
}
function address(session,drawn,route){
  const entry=routes.addressedMessage(session,drawn,route);
  reveal.push({session,drawn,kind:route.kind,target:route.target.kind,workspace:route.target.workspace,
    face:route.face.kind,app:route.face.app,piece:route.piece,entry:entry??0});
  return entry;
}
const scope={assert,describe:(_,f)=>f(),it:(_,f)=>{f();tests++;}};
evaluate(coding('test/app-route.test'),{...scope,...routes,ids,CodingApp,
  codingRoute:{...routes.codingRoute,parse},addressedMessage:address});
evaluate(coding('test/open-dialog.test'),{...scope,closeOf:(set,which)=>
  closeOf(update=>set(open=>{
    const next=update(open);
    dialogs.push({open,which,next:next??''});
    return next;
  }),which)});
assert.equal(tests,8);
for (const rest of [[],['r'],[''],['r','more']])for(const head of ['~new','~inbox'])parse([head,...rest]);
for (const id of ['1','01','1'.repeat(20),'1'.repeat(21),'1.0','0','+7','７',' 7']) {
  parse(['~c',id,'~entry','9007199254740991']);
  parse(['~c',id,'~side','pi.files.pane']);
}
for(const piece of [['~side',''],['~c','7','~thing',''],['~other','~entry','x']])parse(piece);
const target={kind:'workspace',workspace:'a'},face={kind:'app',app:CodingApp};
const drawn={kind:'message',conversation:'7',entry:132};
const route={kind:'target',target,face,piece:routes.codingRoute.format(drawn)};
for (const change of [{kind:'home'},{target:{...target,kind:'thing'}},{face:{...face,kind:'view'}},
  {face:{...face,app:'other'}},{piece:['~c','8','~entry','132']},{piece:['~c','7']},{piece:[]}]){
  address('a',drawn,{...route,...change});
}
address('a',routes.MAIN,route);
console.log('Pi Coding',tests,'tests,',pieces.length,'parses,',reveal.length,'reveal checks,',dialogs.length,'dialog updates');
save('internal/roomcoding/testdata/pi-routes.json',{pieces,reveal,dialogs});
