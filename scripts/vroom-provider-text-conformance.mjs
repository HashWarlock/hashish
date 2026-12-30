// Run the pinned Pi Auth text suite, including source drift checks and
// the real Copilot login function with the suite's in-memory HTTP replies.
// No npm module or executable in the reference checkout is loaded.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {pinnedBlob} from './lib-pinned-react.mjs';

const auth=name=>source('plugins/auth/'+name+'.ts');
function ai(path){
  assert.match(path,/^[A-Za-z0-9_/-]+(?:[.-][A-Za-z0-9_/-]+)*\.ts$/);
  return pinnedBlob('packages/ai/src/'+path);
}
const sites=evaluate(auth('test/pi-ai-sites'),{},'({SITES,OUTSIDE_TEXTS,FLOW_FILES,UNREACHED,DYNAMIC})');
const words=evaluate(auth('pi-ai-texts'),{},
  '({QUESTIONS,OPTIONS,NOTES,FAILURES,questionOf,optionOf,noteOf,placeholderOf,pastedOf,failureOf,publicText,piAiFailure})');
const messages=evaluate(auth('messages'),{authPlugin:{messages:({en})=>en}},'messages');
const {trustedHttpUrl}=evaluate(ai('auth/oauth/trusted-url.ts'),{},'({trustedHttpUrl})');
const {pollOAuthDeviceCodeFlow}=evaluate(ai('auth/oauth/device-code.ts'),{},'({pollOAuthDeviceCodeFlow})');
const original=globalThis.fetch;
const oauth=evaluate(ai('auth/oauth/github-copilot.ts'),{
  GITHUB_COPILOT_MODELS:[],sleep:evaluate(ai('utils/sleep.ts'),{},'sleep'),
  pollOAuthDeviceCodeFlow,trustedHttpUrl,
  fetch(...args){
    assert.notEqual(globalThis.fetch,original,'Copilot must use the test transport');
    return globalThis.fetch(...args);
  },
},'githubCopilotOAuth');
const cases=[],replay=[];
let actions;
const wrapped={...words};
for(const op of ['questionOf','optionOf','noteOf','placeholderOf','pastedOf','failureOf','publicText','piAiFailure']){
  wrapped[op]=(...args)=>{
    const answer=words[op](...args);
    const input=op==='pastedOf'?{notes:args[0]}:{text:args[0],argument:args[1]??''};
    let expected;
    if(op==='failureOf' || op==='piAiFailure'){
      expected={key:answer?.said.key??'',retry:answer?.retry??'',detail:answer?.detail??''};
    }else if(['questionOf','optionOf','noteOf'].includes(op)){
      expected={key:answer==='hidden'?'hidden':answer.key??'',value:answer.text??''};
    }else expected={value:answer??''};
    actions.push({op,...input,expected});
    return answer;
  };
}
const suite=auth('test/pi-ai-texts.test');
assert.ok(suite.includes('const SOURCE = fileURLToPath('));
evaluate(suite.replace(/^const SOURCE = fileURLToPath\(.+;$/m,'const SOURCE = "";'),{
  ...sites,...wrapped,assert,describe:(_,fn)=>fn(),it:(name,run)=>cases.push({name,run}),
  readFileSync:ai,loadProvider:async name=>{
    assert.equal(name,'github-copilot');
    return {auth:{oauth}};
  },
});
for(const {name,run} of cases){
  actions=[];
  await run();
  assert.equal(globalThis.fetch,original);
  if(actions.length)replay.push({name,actions});
}
const count=replay.reduce((sum,item)=>sum+item.actions.length,0);
console.log(cases.length,'Pi callbacks,',replay.length,'with',count,'text operations,',
  cases.length-replay.length,'source-only checks,',sites.SITES.length,'provider text sites');
assert.deepEqual([cases.length,replay.length,count,sites.SITES.length],[264,257,394,135]);
save('internal/auth/testdata/pi-provider-text.json',{cases:replay});

// Ship only fixed strings and presentation metadata. All parsing of
// variable provider input, status handling and redaction is V code.
const literals={},labels={},retries={},details=[];
for(const [kind,rules] of Object.entries({question:words.QUESTIONS,option:words.OPTIONS,
  note:words.NOTES,failure:words.FAILURES})){
  for(const rule of rules){
    for(const phrase of rule.said){
      if(typeof phrase==='string')literals[kind+'|'+phrase]=rule.as;
    }
    for(const key of [rule.as,rule.asCode]){
      if(!key || key==='hidden')continue;
      const label=messages[key];
      assert.ok(label);
      labels[key]=(typeof label==='function'?label('{provider}'):label).replace(/\bPi\b/g,'Vroom');
      if(kind==='failure'){
        retries[key]=rule.retry;
        if(rule.detail==='shown')details.push(key);
      }
    }
  }
}
save('internal/auth/provider-words.json',{literals,labels,retries,details:[...new Set(details)]});
