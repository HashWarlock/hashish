// Run unmodified assertions from Pi with its service boundary bound to V.
// Directory fixtures, timers and worker answers are synthetic. Roles, tools,
// listings, visibility, reservations and settlements run in the V host.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {integration} from './lib-pinned-react.mjs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {stripTypeScriptTypes} from 'node:module';
import {isDeepStrictEqual} from 'node:util';
import {source,evaluate} from './lib-pinned-roam.mjs';

const ts=name=>source('plugins/agent-to-agent/'+name+'.ts');
const suite=name=>ts('test/'+name+'.test');
const dir=await mkdtemp(join(tmpdir(),'vroom-mail-'));
const executable=resolve(process.env.AGENT_SESSION||join(dir,'agent-session'));
const MessagesKind={name:'pi.agent-to-agent.messages',contract:{}};
const prefix='pi__agent_to_agent__messages__';
const {agentTool}=evaluate(source('src/api/v1/shared/agent-names.ts'),{},'{agentTool}');
const conversationKey=id=>String(id);
const {RECEIVER_TEXT}=evaluate(ts('receiver'),{agentTool,MessagesKind},'{RECEIVER_TEXT}');
const PAGE=evaluate(ts('list').split('\n').find(x=>x.startsWith('export const PAGE =')),{},'PAGE');
const Workspace={name:'Workspace'},ThingsList={name:'ThingsList'},NetworkInEffect={},AgentNetwork={},A2AStore={};
const context={},Place={name:'place'},ids={session:x=>x};
const within=()=>undefined;
const until=async(state,done)=>{
  const value=typeof state==='function'?await state():state.value;
  assert.ok(done(value),JSON.stringify(value));
  return value;
};
const eventually=(fn,predicate)=>until(fn,predicate);
class Refusal extends Error {
  constructor(message){
    super(message);
    this.code=message.endsWith('invalid cursor')?'invalid':'forbidden';
    this.details={message:{key:message==='Vroom tools unavailable'?'needsAdmin':message}};
  }
}
const forbidden=reason=>new Refusal(reason);
const isChordError=(error,code)=>error instanceof Refusal&&(!code||error.code===code);
const testServer=source('src/api/v1/testing/kind-server.ts');
const refused=evaluate(testServer.slice(testServer.indexOf('export async function refused('),
  testServer.indexOf('/** Runs tool ',testServer.indexOf('export function messageKey('))),
  {assert,isChordError},'refused');

async function compare(){
  const proc=spawn(executable,[dir],{stdio:['pipe','pipe','inherit']});
  const closed=once(proc,'exit');
  const iterator=createInterface({input:proc.stdout})[Symbol.asyncIterator]();
  let serial=0,control,checks=0;
  const fresh=()=> 'id'+String(++serial).padStart(5,'0');
  const names=new Map();
  const write=line=>proc.stdin.write(line+'\n');
  async function call(op,data={}){
    write(JSON.stringify({op,...data}));
    for(;;){
      const line=await iterator.next();
      assert.ok(!line.done,'V host ended on '+op);
      const result=JSON.parse(line.value);
      if(result.error)throw new Refusal(result.error);
      if(!result.delivery)return result.value;
      const {session,request,author,busy}=result.delivery;
      if(control?.outcome!=='unreachable'){
        control?.sends.push({session,input:{requestId:request,author,whenBusy:busy}});
        await control?.during?.();
      }
      write(control?.outcome??'placed');
    }
  }
  const seedCall=async({from,to,request})=>call('seed',{who:from,id:to,net:await call('network',{id:from}),
    call:request,text:'Fixture'});
  const store={
    started:seedCall,
    owes:({from,to})=>call('owed',{who:from,id:to}),
    sent:({request})=>call('sent',{call:request}),
    inboxOf:({session})=>call('saved',{id:session}),
    setInbox:({session,inbox})=>settings({kind:'server'},session,inbox),
    async replied({from,to,request}){
      // A direct debit in the upstream store test is exercised via a
      // private target and a placed reply in the public V broker.
      await settings({kind:'server'},to,'replies');
      const result=await send(from,await call('network',{id:from}),{session:to,message:'Reply',call:request})
        .catch(error=>{if(!error.message.includes('takes only replies'))throw error;return null;});
      return {kind:result?.as==='reply'?'spent':'none'};
    }
  };
  function actor(p){
    return {who:p.person??p.session??'server',party:p.kind??'person'};
  }
  async function settings(p,id,mode=''){
    const {value,editable}=await call('settings',{...actor(p),id,mode});
    return {editable,value:{inbox:value.inbox,set:value.explicit,private:value.hidden}};
  }
  async function setSessionInbox(id,mode){
    return (await settings({kind:'server'},id,mode)).value;
  }
  const removed=[];
  let inboxRefresh;
  async function inbox(p,id,fn){
    let active;
    const refresh=async()=>{active=await settings(p,id);};
    await refresh();
    inboxRefresh=refresh;
    const ref={
      state:refresh,
      inbox:{get value(){return active.value;}},
      get setInbox(){
        if(active.editable)return async({inbox})=>{
          active=await settings(p,id,inbox);
          return active.value;
        };
      }
    };
    try{return await fn(ref,context);}finally{inboxRefresh=undefined;}
  }
  async function send(who,net,{session:id,call:task,message:text,steer=false}){
    const as=await call('send',{who,net,id,call:task,text,steer});
    if(as==='unknown')throw new Error('under way or its outcome is unknown');
    if(as==='refused')throw new Error(control?.outcome==='unreachable'?'could not be reached':'refused the input');
    assert.ok(['message','reply'].includes(as));
    return {as};
  }
  async function broker(p,at,net){
    const {who,party}=actor(p);
    const granted=await call('members',{who,party,at});
    const ref={granted,release(){}};
    if(granted.includes('send'))ref.send=args=>send(who,net,args);
    if(granted.includes('answer'))ref.answer=({session:id,entries=1})=>call('answer',{who,net,id,entries});
    if(granted.includes('stop'))ref.stop=async({session:id})=>({stopped:await call('stop',{who,net,id})});
    if(granted.includes('list'))ref.list=async({cursor=''})=>{
      const page=await call('list',{who,net,cursor});
      if(!page.next)delete page.next;
      for(const item of page.sessions)if(!item.by)delete item.by;
      return page;
    };
    return ref;
  }
  const as=async(p,at,net,fn)=>fn(await broker(p,at,net),context);
  const asAgents=(session,net,fn)=>as({kind:'worker',session},session,net,fn);
  async function space(op,name,at='',hidden=false){
    const id=fresh();
    await call(op,{name,at,id,hidden});
    names.set(id,name);
    return id;
  }
  const pi=await space('place','Pi');
  const place=(name,at=pi)=>space('place',name,at);
  const session=(name,at,opts={})=>space('session',name,at,opts.private);
  async function override(at,disabled=[]){
    const net=fresh();
    await call('install',{net,at,disabled});
    return net;
  }
  const global=await override(pi);
  const role=async(at,who,role)=>{
    await call('grant',{who,at,role});
    if(inboxRefresh)await inboxRefresh();
  };
  // Pi makes a session private when its agents receive a grant elsewhere.
  const workerRole=async(at,who,level)=>{
    await role(at,who,level);
    if(at!==who)await call('private',{id:who,on:true});
  };
  async function person(name,at){
    const who=fresh();
    await role(at,who,'editor');
    return {person:who,kind:'person',name};
  }
  const hide=(at,net)=>call('hide',{at,net,who:'server'});
  const things={
    setPrivate:({workspace:id,private:on})=>call('private',{id,on}),
    setArchived:({workspace:id,archived:on})=>call('archive',{id,on}),
    setRole:({workspace:at,party,role:level})=>role(at,party.person,level),
    renameWorkspace:({workspace:id,name})=>call('rename',{id,name}),
    moveWorkspace:({workspace:id,to:at})=>call('move',{id,at}),
    move:({workspace:at,thing:net})=>call('relocate',{net,at}),
    remove:({thing:net})=>call('remove',{net,who:'server'}),
    make:({workspace:at,input})=>override(at,input.disabled),
    async removeWorkspace({workspace:id}){
      await call('forget',{id});
      removed.push(id);
    }
  };
  const refs={value:[]};
  async function references(){
    refs.value=(await call('watchers')).map(params=>({params}));
    return refs;
  }
  async function hold(p,at,tracked){
    const name=fresh();
    const network=async()=>{
      const current=await call('note',{who:actor(p).who,at,name});
      await references();
      return current;
    };
    await network();
    return {network,release(){tracked.push(call('unwatch',{name}).then(references));}};
  }
  // For proxy/hold races the original callback can archive the workspace
  // between the initial hold and a fresh V read. Never cache its info.
  const sessionNow=async(id,ctx)=>{
    await ctx.get(Workspace,{workspace:id});
    return await call('facts',{id})??undefined;
  };
  async function targetOf(from,id,ctx){
    if(!await sessionNow(id,ctx))return {kind:'gone'};
    try{await ctx.get(ThingsList,{workspace:id});}
    catch(error){if(isChordError(error,'forbidden'))return {kind:'gone'};throw error;}
    return await call('facts',{id})?{kind:'live'}:{kind:'gone'};
  }
  const host={
    references(type){assert.equal(type,AgentNetwork);return refs;},
    async root(fn,_,{principal:p}={}){
      const tracked=[];
      const ctx={async get(type,{workspace:at,thing:net}={}){
        if(type===A2AStore)return store;
        if(type===NetworkInEffect)return hold(p,at,tracked);
        if(type===MessagesKind.contract){
          if(p)return broker(p,at,net);
          return {switchTool:({tool:name,on})=>call('switch',{who:'server',name,on,net}),release(){}};
        }
        if(type===ThingsList)return {};
        assert.equal(type,Workspace);
        return {info:{value:{name:names.get(at)}},
          hideThing:({thing})=>call('hide',{at,net:thing,who:actor(p).who}),
          removeThing:({thing})=>call('remove',{net:thing,who:actor(p).who})};
      }};
      try{return await fn(ctx);}finally{await Promise.all(tracked);}
    }
  };
  const world={reload:()=>call('reload')};
  const w={place,session,override,as,asAgents,inbox,role:workerRole,hide,global,
    s:{n:{pi,host,person,things,world},removed:()=>removed},close(){}};
  const common={assert,context,refused,forbidden,isChordError,isDeepStrictEqual,within,until,eventually,
    A2AStore,Workspace,ThingsList,Place,MessagesKind,NetworkInEffect,AgentNetwork,PAGE,ids,
    setSessionInbox,sessionNow,targetOf,agentTool,conversationKey,RECEIVER_TEXT,
    controls:()=>control={sends:[],outcome:'placed'},a2aWorld:async()=>w};
  async function run(name,ts,count,extra={}){
    const tests=[],before=[],each=[],after=[];
    evaluate(ts,{...common,...extra,describe:(_,opts,body)=>(body??opts)(),it:(name,fn)=>tests.push({name,fn}),
      before:fn=>before.push(fn),after:fn=>after.push(fn),beforeEach:fn=>each.push(fn)});
    assert.equal(tests.length,count,name);
    for(const fn of before)await fn();
    for(const test of tests){
      try{
        for(const fn of each)await fn();
        await test.fn();
        checks++;
      }catch(error){console.error(name,test.name);throw error;}
    }
    for(const fn of after)await fn();
    console.log(name,tests.length,'passed');
  }
  try{
    await run('contract.server',suite('contract.server'),2);
    await run('inbox-object',suite('inbox-object'),5,{BY:'server'});
    await run('receiver',suite('receiver'),3,{
      receiverSection:({value})=>({render:async({conversationId,agent})=>
        await call('receiver',{known:!!value?.known,main:value?.main??'',id:String(conversationId),
          tools:agent.callable.map(x=>x.name)})||undefined})
    });
    await run('network-object',suite('network-object'),5);
    // The V follower chooses the admitted network and issues start and
    // release events. Bridge those to the upstream stand-in watch handles.
    const detaches=[];
    async function attachNetwork(list,at,hold,observer,ctx){
      const id=fresh();
      const watched=await list.watch(ctx);
      let current,stop;
      async function change(event){
        const on=event.kind==='value';
        const rows=on?event.value.rows.map(({from,thing,hidden})=>({thing,place:from??at,hidden})):[];
        const changes=await call('follow',{id,on,rows});
        for(const {op,thing,place} of changes){
          if(op==='stop'){
            assert.equal(current.thing,thing);
            stop();
            continue;
          }
          assert.equal(op,'start');
          assert.equal(current,undefined);
          const target=hold({thing,place},ctx);
          current={thing,place};
          const abort=new AbortController();
          const opening={abortSignal:abort.signal};
          stop=()=>{
            abort.abort();
            target.release();
            current=undefined;
          };
          const state=await target.state.watch(opening);
          // The stand-in supplies both the error object and the retry.
          const report=s=>{
            if(s.kind==='failed')observer.advance({kind:'failed',error:s.cause.error});
          };
          report(state.value);
          state.start(async event=>report(event.value));
          const ready=target.network.watch(opening).then(value=>{
            if(abort.signal.aborted)return;
            state.stop();
            observer.advance({kind:'value',value:value.value});
            value.start(async event=>observer.advance(event));
            return value.value;
          });
          if(state.value.kind!=='failed')return ready;
        }
        if(!on)observer.advance(event);
      }
      const value=await change({kind:'value',value:watched.value});
      watched.start(change);
      return {value,detach(){
        const held=current;
        if(current)stop();
        watched.stop();
        detaches.push(call('follow',{id,mode:'close'}).then(changes=>{
          assert.deepEqual(changes,held?[{...held,op:'stop'}]:[]);
        }));
      }};
    }
    const timeout=()=>({abortSignal:AbortSignal.timeout(12000)});
    await run('network-follower',suite('network-follower'),2,
      {ids:{workspace:x=>x,thing:x=>x,kind:x=>x},within:timeout,attachNetwork});
    await Promise.all(detaches);
    await run('server',suite('server'),23);
    await run('broker',suite('broker'),8);
    control=undefined;
    if(process.env.MAIL_BENCH==='1'){
      const here=await place('Benchmark'),net=await override(here);
      const sender=await session('Owner',here),ids=[];
      for(let n=0;n<51;n++)ids.push(await session('Peer '+n,here));
      const samples=[];
      const ref=await broker({kind:'worker',session:sender},sender,net);
      for(let run=-3;run<31;run++){
        const start=process.hrtime.bigint();
        const first=await ref.list({});
        const second=await ref.list({cursor:first.next});
        const elapsed=Number((process.hrtime.bigint()-start)/1000n);
        assert.deepEqual([...first.sessions,...second.sessions].map(x=>x.session),ids);
        assert.equal(second.next,undefined);
        if(run>=0)samples.push(elapsed);
      }
      console.log('two-page discovery us',JSON.stringify(samples));
    }
    const workerPlace=await place('Workers');
    const workerNetwork=await override(workerPlace);
    const main=await session('Main',workerPlace);
    const me=()=>main;
    const peer=(name,hidden=false)=>session(name,workerPlace,{private:hidden});
    const callable=()=>call('callable',{who:main});
    const brokerNames=(await callable()).filter(name=>['send','stop','answer','list'].includes(name.slice(prefix.length)));
    assert.equal(brokerNames.length,4);
    const child=await call('children',{tools:await callable()});
    const brokerTools=()=>brokerNames.map(name=>({name,scope:child.scopes[name]}));
    assert.deepEqual(await call('callable',{who:main,sub:true}),[]);
    const h={workspace:main,respond(){},sections:()=>sections};
    const sections=new Map();
    const worker=async(code)=>{
      const names=await callable();
      const prompt=await call('receiver',{known:true,id:'main',main:'main',tools:names});
      sections.clear();
      if(prompt)sections.set('a2a',prompt);
      if(code==='return {};')return {};
      if(code==='return await tools.pi__subagents__tools__list({});'){
        return {tools:child.names.map(name=>({name}))};
      }
      // Only dispatch a single literal tool call from the pinned tests.
      const [,verb,raw]=code.match(/^return await tools\.pi__agent_to_agent__messages__(send|stop|answer|inbox|list)\((\{[^}]*\})\);$/)??[];
      assert.ok(verb&&names.includes(prefix+verb),code);
      const args=JSON.parse(raw.replace(/(\w+): /g,'"$1": '));
      try{
        if(verb==='inbox'){
          const actor={kind:'worker',session:main};
          const view=await settings(actor,args.session);
          if(args.inbox&&!view.editable){
            await assert.rejects(settings(actor,args.session,args.inbox),Refusal);
            throw new Refusal('agent-to-agent: setting session '+args.session+
              "'s inbox needs Admin there (pi__things__workspace__ask_elevation asks for Admin for your session or a place above it)");
          }
          return view.value;
        }
        const ref=await broker({kind:'worker',session:main},main,await call('network',{id:main}));
        return await ref[verb]({...args,call:fresh()});
      }catch(error){
        if(!(error instanceof Refusal))throw error;
        return {error:'Error: '+error.message};
      }
    };
    // Exclude the upstream loop that launches a real model. Scope and
    // namespace reports come from the native Durable child catalog.
    const file=suite('worker');
    await run('worker',file.slice(file.indexOf('async function answersOf('),file.indexOf('/** The tools the main conversation'))
      +file.slice(file.indexOf('describe("the receiver')),9,
      {me,peer,callable,brokerTools,h,t:{host},anna:{person:'owner'},seed:workerNetwork,script:worker,
        thingsStore:async()=>things,fauxAssistantMessage:x=>x,fauxText:x=>x});
    const browserTests=suite('web');
    const sizes=evaluate(source('src/api/v1/testing/browser.ts').split('\n')
      .filter(line=>/^export const (DESKTOP|PHONE):/.test(line)).join('\n'),{},'{DESKTOP,PHONE}');
    const {chromium}=integration('playwright');
    const chrome=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
    const layout=await readFile('test/integration/agent_mail/panel.html','utf8');
    const logo=await readFile('docs/vroom/brand/vroom.svg');
    const OneThing={};
    async function pageWorld({viewport}){
      const {width,height}=viewport;
      const page=await chrome.newPage({viewport:{width,height},isMobile:viewport.phone,hasTouch:viewport.phone});
      page.setDefaultTimeout(7000);
      const errors=[];
      page.on('pageerror',e=>errors.push(e.message));
      const team=await place('Billing');
      const party=await person('Editor',team);
      let id,level='editor';
      const render=async(share,status='')=>{
        const fragment=await call(share?'share':'panel',{id,who:party.person});
        return layout.replace('{{title}}',share?'Network access':'Tools and inbox')
          .replace('{{status}}',status).replace('{{role}}',level==='editor'?'Editor · You can change the inbox.':'Viewer · Read only.')
          .replace('{{link}}',share?'/settings':'/share').replace('{{action}}',share?'Back to settings':'View network access')
          .replace('{{body}}',()=>fragment);
      };
      // Synthetic origin, no network. Full document requests and form posts
      // are served by the same V process. Reload always reads SQLite again.
      await page.route('**/*',async route=>{
        try{
          const req=route.request();
          const url=new URL(req.url());
          if(url.origin!=='https://vroom.test')return route.abort();
          if(url.pathname==='/logo.svg')return route.fulfill({body:logo,contentType:'image/svg+xml'});
          if(!['/settings','/share'].includes(url.pathname))return route.abort();
          if(req.method()==='POST'){
            const mode=new URLSearchParams(req.postData()).get('inbox');
            assert.ok(['open','replies'].includes(mode));
            await settings(party,id,mode);
            return route.fulfill({status:303,headers:{location:'/settings?changed=1'}});
          }
          const body=await render(url.pathname==='/share',url.search?'Inbox saved.':'');
          await route.fulfill({body,contentType:'text/html; charset=utf-8'});
        }catch(error){errors.push(error.message);await route.abort();}
      });
      const probe=async(part,{w})=>{
        id=w;
        await page.goto('https://vroom.test/'+(part==='share'?'share':'settings'));
        assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
      };
      const shows=async selector=>{
        const item=page.locator(selector);
        await item.waitFor();
        if(selector.includes('data-pick')){
          const box=await item.boundingBox();
          assert.ok(box&&box.y>=0&&box.x>=0&&box.x+box.width<=width+1&&box.y+box.height<=height+1);
          if(viewport.phone)assert.ok(Math.abs(box.width-width)<1,'full width mobile sheet');
          else assert.ok(box.width<width/2,'desktop popup');
        }
      };
      const browser={errors,click:s=>page.locator(s).click(),reload:()=>page.reload(),text:s=>page.locator(s).innerText()};
      const server={errors,host:{get:async type=>{
        if(type===OneThing)return {thing:{value:global}};
        assert.equal(type,A2AStore);
        return store;
      }}};
      return {team,party,probe,shows,page:{browser,server},raw:page,
        role:(_,name,{workspace})=>role(workspace,party.person,name),
        store:fn=>fn({makeWorkspace:({workspace,name})=>session(name,workspace)},context),
        async viewer(){level='viewer';await role(team,party.person,level);await page.reload();},
        close:()=>page.close()};
    }
    try{
      await run('web',browserTests,2,{...sizes,BROWSER_SKIP:false,THINGS_PROBE:{},pageWorld,sessionOf:x=>x,
        SessionWorkspace:{name:'session'},OneThing,ids:{plugin:x=>x}});
      const view=await pageWorld({viewport:sizes.DESKTOP});
      try{
        const id=await session('Deploy',view.team);
        await view.probe('settings-thing',{w:id});
        await view.shows('[data-a2a-inbox="open"]');
        const button=view.raw.locator('[data-a2a-inbox-pick]');
        await button.press('Enter');
        await view.shows('[data-pick-option="replies"]');
        await view.raw.keyboard.press('Escape');
        await view.raw.locator('[popover]').waitFor({state:'hidden'});
        await view.viewer();
        assert.equal(await button.count(),0);
        await assert.rejects(settings(view.party,id,'replies'),Refusal);
        assert.equal((await settings(view.party,id)).value.inbox,'open');
        assert.deepEqual(view.page.browser.errors,[]);
      }finally{await view.close();}
    // Compare Pi's original card functions before exposing the results
    // to its stand-in tests. Message previews require explicit permission.
    const labels=evaluate(ts('messages'),{agentToAgentPlugin:{messages:x=>x.en}},'messages');
    const expected=new Map(),cardSamples={};
    evaluate(ts('cards'),{agentTool,MessagesKind,messages:{message:key=>labels[key]},
      toolCard:(_,name,card)=>expected.set(name,card)},'a2aCards')({});
    assert.equal(expected.size,5);
    for(const [name,card] of expected){
      const samples=cardSamples[name]={};
      for(const args of [{session:'s'},{session:'s',inbox:'replies'}]){
        const status=samples[args.inbox?'write':'read']={};
        for(const method of ['describe','running']){
          const got=await call('card',{name,on:method==='running',text:JSON.stringify(args)});
          status[method]={kind:got.kind,verb:got.verb};
          assert.deepEqual(status[method],card[method]({args:{kind:'object',value:args}}));
        }
      }
    }
    for(const message of ['  First line \nSecret second line','\nOther',17]){
      const name=prefix+'send',value={message};
      const got=await call('card',{name,known:true,text:JSON.stringify(value)});
      assert.equal(got.description||undefined,expected.get(name).description({args:{kind:'object',value}}));
      assert.equal((await call('card',{name,text:JSON.stringify(value)})).description,'');
    }
    // Substitute markup from V for JSX component mounts. The stand-ins
    // inject admitted state. The full form test above uses real SQLite.
    const fragment=options=>call('fragment',{id:'deploy',...options});
    const parts={};
    for(const role of ['none','read','edit'])for(const hidden of [true,false])for(const saved of [true,false]){
      for(const name of ['open','replies']){
        parts[[role,hidden,saved,name]]=await fragment({known:role!=='none',on:true,steer:saved,hidden,name,role});
      }
    }
    parts.place=await fragment({known:true});
    for(const on of [true,false])for(const known of [true,false])for(const sub of [true,false]){
      for(const name of ['','Global']){
        parts[[on,known,sub,name]]=await fragment({mode:'share',on,known,sub,name});
      }
    }
    const pinned=source('plugins/agent-to-agent/test/web.stand-ins.test.tsx');
    const replaced=pinned.slice(pinned.indexOf('const text = () => document.body')).replace(/p\.render\(([\s\S]*?)\);/g,(_,jsx)=>{
      const rows=[...jsx.matchAll(/<(ThingPart|SharePartsAt) ([^>]+?)\/>/g)].map(([,type,props])=>({
        part:type,session:props.includes('workspace={deploy}'),thing:props.includes('thing={network}')
      }));
      assert.ok(rows.length>0);
      return 'p.render('+JSON.stringify(rows)+');';
    });
    const page=await chrome.newPage();
    const errors=[];
    page.on('pageerror',error=>errors.push(error.message));
    await page.route('**/*',route=>route.abort());
    const words=Object.fromEntries(Object.entries(labels).filter(([,value])=>typeof value==='string'));
    const titles=await page.evaluate(async({js,parts,cardSamples,words,prefix})=>{
      const testCases=[],failures=[];
      window.addEventListener('error',event=>failures.push(event.message));
      const equal=(a,b)=>{if(a!==b)throw Error(JSON.stringify([a,b]));};
      const checks={equal,deepEqual:(a,b)=>equal(JSON.stringify(a),JSON.stringify(b)),
        ok:(v,n)=>{if(!v)throw Error(n??'Missing value');},match:(s,r)=>equal(r.test(s),true)};
      const cards=new Map();
      for(const [name,variants] of Object.entries(cardSamples)){
        const card={};
        for(const method of ['describe','running']){
          card[method]=call=>variants['inbox' in call.args.value?'write':'read'][method];
        }
        cards.set(name,{value:{card}});
      }
      const NONE={kind:'none'},GLOBAL={kind:'network'};
      let active;
      const shownNetwork={set:value=>active.update(value)};
      async function open(seed={}){
        let access=seed.admits??'edit',place=seed.note??'read',network=seed.network??GLOBAL;
        let inbox=seed.inbox??{inbox:'open',set:false,private:false};
        const log={calls:[]};
        let rows=[];
        const render=(input=rows)=>{
          rows=input;
          document.body.innerHTML='<form>'+rows.map(row=>{
            if(row.part==='ThingPart')return row.session?parts[[access,inbox.private,inbox.set,inbox.inbox]]:parts.place;
            return parts[[row.session,place!=='none',row.thing,network.kind==='none'?'':'Global']];
          }).join('')+'</form>';
          document.forms[0].onsubmit=e=>{
            e.preventDefault();
            checks.equal(e.submitter.name,'inbox');
            log.calls.push({method:'setInbox',args:{inbox:e.submitter.value}});
            inbox={...inbox,set:true,inbox:e.submitter.value};
            render();
          };
        };
        const byText=matcher=>{
          const found=[...document.querySelectorAll('button,strong,small,p')].find(el=>
            typeof matcher==='string'?el.textContent===matcher:matcher.test(el.textContent));
          checks.ok(found,String(matcher));
          return found;
        };
        const byRole=(role,{name})=>[...document.querySelectorAll('[role="'+role+'"],'+role)].find(el=>
          el.getClientRects().length&&(typeof name==='string'?el.textContent===name:name.test(el.textContent)))??null;
        active={render,log,errors:failures,host:{registry:async()=>({value:cards})},
          close:()=>document.body.replaceChildren(),
          screen:{findByText:byText,getByText:byText,findByRole:byRole,queryByRole:byRole},
          user:{click:el=>el.click()},update:value=>{network=value;render();},
          behavior:{setTicks:(_,role)=>{place=role;render();}}};
        return active;
      }
      const scope={describe:(_,fn)=>fn(),it:(name,run)=>testCases.push({name,run}),assert:checks,open,
        waitFor:fn=>fn(),shownNetwork,NONE,GLOBAL,context:{},ToolCards:{},MessagesKind:{name:'messages'},
        agentTool:(_,verb)=>prefix+verb,messages:{message:key=>words[key]},deploy:'deploy',sessionOf:x=>x};
      Function(...Object.keys(scope),'"use strict";let page;\n'+js)(...Object.values(scope));
      for(const {name,run} of testCases){
        try{await run();}catch(error){throw Error(name+' '+error.message);}
        await active.close();
      }
      return testCases.map(test=>test.name);
    },{js:stripTypeScriptTypes(replaced),parts,cardSamples,words,prefix});
    assert.equal(titles.length,10);
    assert.deepEqual(errors,[]);
    await page.close();
    console.log('web.stand-ins',titles.length,'passed');
    checks+=titles.length;
    }finally{await chrome.close();}
    assert.equal(checks,69);
    console.log(checks,'pinned agent-to-agent callbacks passed');
  }finally{
    proc.stdin.end();
    const [code,signal]=await closed;
    assert.equal(signal,null);
    assert.equal(code,0);
  }
}
try{
  if(!process.env.AGENT_SESSION){
    execFileSync('.tools/v/v',['-cc','gcc','-o',executable,'test/integration/agent_mail'],{stdio:'inherit'});
  }
  await compare();
}finally{
  await rm(dir,{recursive:true,force:true});
}
