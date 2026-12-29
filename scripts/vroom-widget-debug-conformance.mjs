import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
const widget=name=>source('plugins/html-widgets/'+name+'.ts');
const debug=name=>source('plugins/debug/'+name+'.ts');
const bounds=Object.fromEntries(['ERROR_MAX','PRESENCE_MAX','RUN_VALUE_MAX','SEND_MAX','STATE_OPS_MAX'].map(k=>{
  const line=widget('contract').split('\n').find(s=>s.startsWith('export const '+k+' = '));
  return [k,evaluate(line,{},k)];
}));
const channel=JSON.parse(widget('own').match(/const BRIDGE_CHANNEL = (.*);/)[1]);
const {bridgeMessage,withinSend}=evaluate(widget('bridge-message'),{...bounds,BRIDGE_CHANNEL:channel},'{bridgeMessage,withinSend}');
const frames=[];
function push(value){
  const result=bridgeMessage(value);
  frames.push({raw:JSON.stringify(value),expected:result?JSON.stringify(result):''});
}
for(const v of [null,0,'',[],{},{kind:'ready'},{channel:'other',kind:'ready'},{channel,kind:'no'}])push(v);
for(const m of [{kind:'ready',extra:1},{kind:'change',ops:[]},{kind:'change',id:'a',ops:[1,{k:'a'}]},
  {kind:'presence-set',json:'null'},{kind:'presence-set',json:false},{kind:'presence-set',json:''},
  ...['console','blocked','other'].map(source=>({kind:'error',source,text:'test'})),
  {kind:'error',text:''},{kind:'error',text:2},{kind:'error',text:'x'.repeat(2001)}])push({channel,...m});
for(const id of [null,1,'','1','💬'.repeat(32),'x'.repeat(65)])for(const m of [
  {kind:'answer',ok:true},{kind:'answer',ok:true,json:'42'},{kind:'answer',ok:false,error:'bad'},
  {kind:'answer',ok:true,json:null},{kind:'answer',ok:1},{kind:'answer',ok:false,error:1},
  {kind:'send',json:1},{kind:'send',json:''},{kind:'send',json:'{}'},{kind:'change',ops:[1]}])push({channel,id,...m});
const limits=[];
for(const [kind,n] of [['send',bounds.SEND_MAX],['presence-set',bounds.PRESENCE_MAX],['answer',bounds.RUN_VALUE_MAX],['change',bounds.STATE_OPS_MAX]]){
  for(const len of [n-1,n,n+1]){
    const value={channel,id:'a',kind,ok:true,...(kind==='change'?{ops:Array(len).fill(1)}:{json:'a'.repeat(len)})};
    const out=bridgeMessage(value);
    limits.push({kind,len,accept:!!out && (kind!=='send'||withinSend(value.json)),error:out?.answer?.error??''});
  }
}
const tests=[];
const runner={assert,describe:(_,f)=>f(),it:(name,f)=>{f();tests.push(name)}};
const {rawJson}=evaluate(debug('raw-json'),{},'{rawJson}');
evaluate(debug('test/raw-json.test'),{...runner,rawJson});
const INFO_SECTIONS=JSON.parse(debug('contract.web').match(/const INFO_SECTIONS = (\[.*\])/)[1]);
const spec=source('plugins/harness/contract.ts').match(/const ConversationKey = str<ConversationKey>\((.+)\);/)[1];
const key=evaluate('const key = '+spec,{},'key');
const info=evaluate(debug('info-route'),{INFO_SECTIONS,ConversationKey:key,
  checkValue:(s,v)=>v.length<=s.max && new RegExp(s.pattern).test(v)?undefined:'bad'},'{infoRoute,INFO_START}');
evaluate(debug('test/info-route.test'),{...runner,...info});
const routes=[];
for(const section of [...INFO_SECTIONS,'secrets',''])for(const suffix of [[],['1'],['0'],['03'],['5','extra'],['9'.repeat(20)],['1'.repeat(21)],['1a']]){
  const parts=section===''&&suffix.length===0?[]:[section,...suffix];
  const value=info.infoRoute.parse(parts)?.value;
  routes.push({parts,section:value?.section??'',conversation:value?.conversation??'',canonical:value?info.infoRoute.format(value):[]});
}
const records=[null,1,'x',[true,{data:'retained'}],{type:'image',data:'A'},...['','A','ABC','AAAA','ABC==','💬a','A'.repeat(4000)].map(data=>({
  content:[{type:'image',mimeType:'image/png',data},{type:'text',text:'caption'}],data:'text',nested:{image:{type:'image',mimeType:'image/png',data}}}))
].map(v=>({raw:JSON.stringify(v),expected:JSON.stringify(rawJson(v))}));
save('internal/roomplugins/testdata/pi-widget-debug.json',{frames,limits,tests,routes,records});
console.log(frames.length,'messages,',limits.length,'boundaries,',tests.length,'debug tests,',routes.length,'routes,',records.length,'raw records');
