// Run the pinned Markdown send callbacks against the native Vroom editor
// and turn journal. The pinned code only sees a synthetic, signed fixture.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {createHash} from 'node:crypto';
import {once} from 'node:events';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {setFlagsFromString} from 'node:v8';
import {runInNewContext} from 'node:vm';
import {integration} from './lib-pinned-react.mjs';
import {evaluate,source} from './lib-pinned-roam.mjs';

const directory='plugins/markdown-documents/';
const suite=file=>source(directory+'test/'+file);
const harness=source('plugins/harness/contract.ts');
const drawnInput=evaluate(harness.slice(harness.indexOf('export function drawnInput('),
  harness.indexOf('/**\n * What the sender of input')),{INPUT_ENTRY:'pi.harness.input'},'drawnInput');
const limits=evaluate(source(directory+'contract.ts').split('\n')
  .filter(line=>/^export const (DOCUMENT_BYTES_MAX|QUOTE_MAX) =/.test(line)).join('\n'),{},'{DOCUMENT_BYTES_MAX,QUOTE_MAX}');
const server=source('src/api/v1/testing/kind-server.ts');
const refused=evaluate(server.slice(server.indexOf('export async function refused('),
  server.indexOf('/** Runs tool ',server.indexOf('export function messageKey('))),
  {assert,isChordError:error=>error instanceof Refusal},'refused');
class Refusal extends Error {
  constructor(reason) {
    super(reason);
    const [code,key]=reason.split('/');
    this.code=code;
    this.details={message:{key}};
  }
}
const temp=await mkdtemp(join(tmpdir(),'vroom-delivery-'));
const executable=resolve(process.env.DOCUMENT_SESSION||join(temp,'document-session'));
const DocumentKind={name:'pi.markdown-documents.document',contract:'document'};
const ids={session:id=>id,thing:id=>id};
const sha=value=>'sha256:'+createHash('sha256').update(value).digest('hex');
const place='planning',pi='pi',context={};
const anna={person:'anna',name:'Contributor'};
const person=async (_,args)=>({person:args.name.toLowerCase()});
const people=new Map();
const principal=actor=>actor.kind==='worker'?'worker':people.get(actor.person)??actor.person;
const key=id=>'billing/38ab09a4-a3b4-4d2a-a345-2448f6884b40/'+id+'/';
const wait=source('test/until.ts');
const collected=evaluate(wait.slice(wait.indexOf('export async function collected('),
  wait.indexOf('/** A deadline code armed')), {setFlagsFromString,runInNewContext},'collected');
// Roam's tuple envelope maps to a revision and UTF-16 offsets. This
// comparison does not load the upstream collaborative text implementation.
const IdList={loadCompact:({bunchId,length})=>({at(counter){
  assert.ok(Number.isInteger(counter)&&counter>=0&&counter<length);
  return {bunchId,counter};
}})};
const within=()=>undefined;
const until=async (state,ok)=>{
  const current=await state();
  assert.ok(ok(current),JSON.stringify(current));
  return current;
};

async function compare(){
  const proc=spawn(executable,[temp],{stdio:['pipe','pipe','inherit']});
  const closed=once(proc,'exit');
  proc.stdin.on('error',()=>{});
  const replies=createInterface({input:proc.stdout})[Symbol.asyncIterator]();
  async function call(op,args={}){
    proc.stdin.write(JSON.stringify({op,who:'anna',...args})+'\n');
    const reply=await replies.next();
    assert.ok(!reply.done,'V document fixture terminated on '+op);
    const result=JSON.parse(reply.value);
    if(result.error)throw new Refusal(result.error);
    return result.value;
  }
  async function makeThing(_,kind,{workspace,name,input,by}){
    assert.equal(kind,DocumentKind);
    const who=principal(by);
    const thing=await call('make',{at:workspace,who,name,input:JSON.stringify(input)});
    if(who==='anna'){
      // Vroom identifies contributors by a document-local pseudonym.
      anna.person=sha(key(thing)+sha(who));
      people.set(anna.person,who);
    }
    return {thing};
  }
  async function hold(actor,doc){
    const who=principal(actor);
    const request=(op,args)=>call(op,{who,doc,...args});
    const granted=await request('hold');
    const readText=()=>request('read');
    const {revision}=await readText();
    const snapshots=new Map();
    async function textOpen(){
      const {revision,markdown}=await readText();
      const lineage=doc+'/'+revision;
      const ids={bunchId:lineage,length:markdown.length};
      snapshots.set(lineage,{revision,ids});
      return {snapshot:{lineage,ids},client:1};
    }
    async function send({comments,requestId}){
      let rev;
      const batch=comments.map(({anchor,text})=>{
        if(!anchor)return {text,deleted:true};
        const snapshot=snapshots.get(anchor.lineage);
        if(!snapshot||(rev!=null&&rev!==snapshot.revision))throw new Refusal('invalid/textMoved');
        rev=snapshot.revision;
        for(const [bunch,counter] of [anchor.start,anchor.end]){
          if(bunch!==snapshot.ids.bunchId||!Number.isInteger(counter)||counter<0||counter>=snapshot.ids.length){
            throw new Refusal('invalid');
          }
        }
        return {start:anchor.start[1],end:anchor.end[1]+1,text};
      });
      return request('send',{request:requestId,rev:rev??(await readText()).revision,comments:batch});
    }
    const state=async()=>{
      try{await readText();return {kind:'live'};}
      catch(e){
        if(e.message!=='Document operation unavailable')throw e;
        return {kind:'failed',cause:{kind:'denied'}};
      }
    };
    async function text(){
      const delta=await request('delta',{rev:revision});
      assert.equal(delta.reset,false);
      const inserts=delta.text ? [[0,null,delta.start,delta.text]] : [];
      return {rows:[[0,null,delta.revision,0,inserts]]};
    }
    const ref={granted,readText,textOpen,send,state,text};
    if(granted.includes('write'))Object.assign(ref,{
      edit:({edits})=>request('edit',{edits}),
      writeText:async({markdown})=>request('write',{rev:(await readText()).revision,text:markdown}),
      textEdit:({mutations,lineage})=>{
        const [[kind,prior,offset,,start,text]]=mutations;
        assert.deepEqual([mutations.length,kind,prior,offset,start],[1,2,null,0,0]);
        return request('type',{rev:snapshots.get(lineage).revision,text});
      },
    });
    return ref;
  }
  const link=actor=>({get:(contract,{thing})=>contract===DocumentKind.contract?hold(actor,thing):{}});
  const host={root:fn=>fn(link(anna)),get:async()=>({}),async registry(){
    const {name,plugin,people,agents}=await call('kind');
    const make={atLeast:{people,agents},for:people&&agents?'all':people?'people':'agents'};
    return {value:new Map([[name,{plugin,value:{make}}]])};
  }};
  const t={host,client:async actor=>({root:fn=>fn(link(actor))})};
  let active;
  const n={host,pi,workspace:async id=>id==='s1'?place:id,
    person:name=>person(t,{name}),
    thingIn:(at,name,input)=>call('make',{at,name,input:JSON.stringify(input)}),
    role:(at,doc,actor,role)=>call('role',{at,doc,role,who:principal(actor)}),
    granted:(actor,at,doc)=>n.holding(actor,at,doc,ref=>[...ref.granted].sort()),
    reload:()=>call('reload',active),
    async holding(actor,at,doc,fn){
      const ref=await hold(actor,doc);
      active={who:principal(actor),doc};
      try{return await fn(ref,link(actor));}
      finally{
        await call('release',active);
        await assert.rejects(call('read',active),/invalid\/hold/);
        active=undefined;
      }
    },
    things:{remove:({thing})=>call('remove',{doc:thing})},
  };
  const kindHooks=async()=>({deleted:doc=>call('deleted',{doc})});
  const answeredOn=async(doc,count)=>{
    const entries=await call('entries',{doc});
    assert.equal(entries.length,count);
    for(const entry of entries){
      assert.equal(entry.kind,'pi.markdown-documents.comments');
      assert.equal(drawnInput(entry).data.document,doc);
    }
    return entries;
  };
  async function run(ts,count){
    const cases=[];
    evaluate(ts,{assert,context,place,pi,n,t,anna,ids,person,refused,DocumentKind,makeThing,
      kindHooks,drawnInput,answeredOn,IdList,within,until,collected,ThingKinds:'kinds',Things:'things',thingsStore:async()=>({pi}),
      ...limits,describe:(_,fn)=>fn(),it:(title,fn)=>cases.push({title,fn})});
    assert.equal(cases.length,count);
    for(const {title,fn} of cases){
      try{await fn();console.log('PASS',title);}
      catch(e){console.error('FAIL',title);throw e;}
    }
  }
  try{
    const sends=suite('send.test.ts');
    await run(sends.slice(sends.indexOf('const MARKDOWN'),sends.indexOf('let t:'))+
      sends.slice(sends.indexOf('async function documentHere'),sends.indexOf("/** The session's main conversation"))+
      sends.slice(sends.indexOf('const HM:')),11);
    const tests=suite('server.test.ts');
    const cases=tests.match(/^\tit\([^]*?^\t\}\);/gm);
    assert.equal(cases.length,19);
    // Worker creation uses the brokered document tool. The registered
    // human maker and the worker share the Vroom kind declaration.
    await run(tests.slice(tests.indexOf('const DOCUMENTS ='),tests.indexOf('let n:'))+
      tests.slice(tests.indexOf('const documentIn ='),tests.indexOf('describe("the kind"'))+
      tests.slice(tests.indexOf('const comments = [{ text: "Shorter?"'),tests.indexOf('\tit("is refused for a document living'))+
      cases.join('\n'),19);
  }finally{
    proc.stdin.end();
    const [code]=await closed;
    assert.equal(code,0,'V document session did not close cleanly');
  }
}

async function compareRows(){
  const {chromium}=integration('playwright');
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  try{
    const page=await browser.newPage();
    const errors=[];
    page.on('pageerror',e=>errors.push(e.message));
    await page.route('**/*',route=>route.abort());
    await page.setContent(await readFile('examples/vroom/reviews/editor.html','utf8'));
    const rows=suite('send-row.stand-ins.test.tsx');
    const ts=rows.slice(rows.indexOf('async function drawn(data')).replace('<Sent data={data} />','data');
    const titles=await page.evaluate(async js=>{
      const cases=[];
      const checks={
        equal:(a,b)=>{if(a!==b)throw Error('Text differs: '+a);},
        ok:value=>{if(!value)throw Error('Missing row');},
        deepEqual:(a,b)=>checks.equal(JSON.stringify(a),JSON.stringify(b)),
        doesNotMatch:(text,pattern)=>checks.ok(!pattern.test(text)),
      };
      const errors=[];
      window.addEventListener('error',e=>errors.push(e.message));
      Function('describe','it','assert','pageStandIns','ids','DocumentKind','context','waitFor',
        '"use strict";let page;\n'+js)((_,fn)=>fn(),(title,fn)=>cases.push({title,fn}),
          checks,async()=>({render:window.presentSent,errors}),{thing:id=>id},{},{},fn=>fn());
      for(const test of cases)await test.fn();
      return cases.map(test=>test.title);
    },stripTypeScriptTypes(ts));
    assert.equal(titles.length,2);
    assert.deepEqual(errors,[]);
    for(const title of titles)console.log('PASS',title);
  }finally{await browser.close();}
}

try{
  if(!process.env.DOCUMENT_SESSION){
    execFileSync('.tools/v/v',['-cc','gcc','-o',executable,'test/integration/document_session'],{stdio:'inherit'});
  }
  await compare();
  await compareRows();
}finally{await rm(temp,{recursive:true,force:true});}
