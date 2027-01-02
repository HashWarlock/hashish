// Run the pinned callbacks with synthetic people, workspaces and models.
// V owns the switches, independent edit state, offers, commit checks,
// markup, worker admission, recovery and delivery. No live server is used.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {integration} from './lib-pinned-react.mjs';
import {pinnedToolKind} from './vroom-model-contract.mjs';

const sub=name=>source('plugins/subagents/'+name+'.ts');
const test=name=>sub('test/'+name+'.test');
const harness=name=>source('plugins/harness/'+name+'.ts');
const part=(s,a,b)=>{
  const i=s.indexOf(a),j=b?s.indexOf(b,i+1):s.length;
  assert.ok(i>=0&&j>i,a);
  return s.slice(i,j);
};
const id=x=>x,noop=()=>{};
const roles=evaluate(part(source('src/things/rungs.ts'),'export const RUNGS',';')+';',{},'RUNGS');
const Kind=evaluate(sub('contract'),{
  MANAGE:'manage',admin:'admin',viewer:'viewer',editor:'editor',AgentTools:{},
  obj:id,arr:id,oneOf:id,str:id,method:id,bool:noop,nul:noop,opt:id,messages:{message:id},
  subagentsPlugin:{thing:(name,data)=>({name:'pi.subagents.'+name,...data})}
},'SubagentToolsKind');
const {model,memberNames,ticksOf}=pinnedToolKind({Kind,roles,source,part,run:evaluate});
const SubagentToolsKind={name:Kind.name,...model};
const {subagentTool,SUBAGENT_ACTIONS}=evaluate(sub('names'),{},'{subagentTool,SUBAGENT_ACTIONS}');
const {agentKind,agentTool}=evaluate(source('src/api/v1/shared/agent-names.ts'),{},'{agentKind,agentTool}');
const Workspace={name:'pi.things.workspace'};
const ROLE_FIX=evaluate(harness('role-fix'),{agentTool,Workspace},'ROLE_FIX');
const forbidden=message=>Error(message);
const mayNot=evaluate(part(harness('get-thing'),'function mayNot(','/**'),{forbidden},'mayNot');
const mayNotMake=evaluate(part(harness('agent-make'),'async function mayNotMake('),{
  ThingKindsView:{},agentKind,agentTool,Workspace,ROLE_FIX,forbidden,messages:{message:id},withTicks:noop
},'mayNotMake');
const dir=await mkdtemp(join(tmpdir(),'vroom-subagent-'));
const exe=resolve(process.env.SUBAGENT_SESSION||join(dir,'session'));
const context={},pi='pi',ids={session:id,thing:id};
let run,serial=0,count=0;
const newRoot=()=>mkdtemp(join(dir,'case-'));
async function launch(root=newRoot()){
  if(run)await run.close();
  const proc=spawn(exe,[await root],{stdio:['pipe','pipe','inherit']});
  const end=once(proc,'exit'),lines=createInterface({input:proc.stdout})[Symbol.asyncIterator]();
  let queue=Promise.resolve();
  run={
    call(op,data){
      const reply=queue.then(async()=>{
        proc.stdin.write(JSON.stringify({op,...data})+'\n');
        const line=await lines.next();
        assert.ok(!line.done,'V host stopped on '+op);
        const {value,error}=JSON.parse(line.value);
        if(error)throw Error(error);
        return value;
      });
      queue=reply.catch(noop);
      return reply;
    },
    async close(){
      await queue;
      proc.stdin.end();
      const [code]=await end;
      assert.equal(code,0);
    }
  };
}
const call=(op,data={})=>run.call(op,data);
const until=async(state,ok)=>{
  const value=typeof state==='function'?await state():state.value;
  assert.ok(ok(value),JSON.stringify(value));
  return value;
};
const seeded=async()=>pi;
async function cases(title,ts,scope,n){
  const tests=[];
  let before,after;
  evaluate(ts,{assert,context,SubagentToolsKind,ids,seeded,within:noop,until,eventually:until,
    describe:(_,fn)=>fn(),beforeEach:fn=>before=fn,afterEach:fn=>after=fn,
    it:(title,fn)=>tests.push({title,fn,before,after}),...scope});
  assert.equal(tests.length,n,title);
  for(const t of tests){
    await launch();
    await call('make');
    await t.before?.();
    try{await t.fn();}catch(e){console.error(t.title);throw e;}finally{await t.after?.();}
    count++;
  }
  console.log('Pi subagents',title,tests.length);
}

async function contract(){
  await cases('contract',test('contract'),{memberNames,ticksOf},3);
  await launch();
  await call('make');
  const {info,contract}=model;
  assert.deepEqual(await call('spec'),{
    name:Kind.name,version:contract.version,override:info.override,...memberNames(contract),
    seed:info.seed.name,off:[],create:info.make.atLeast,
    ticks:ticksOf(contract).map(({name,gives})=>({
      name,gives,audience:info.for[name],people:info.atLeast[name].people.rung,
      agents:info.atLeast[name].agents.rung
    })).sort((a,b)=>a.name.localeCompare(b.name))
  });
  const all=SUBAGENT_ACTIONS.map(subagentTool);
  for(const agent of [true,false])for(const role of ['none',...roles]){
    const who={role,agent,id:'place'+(++serial)};
    const rank=roles.indexOf(role);
    const field=agent?'agents':'people';
    const allowed=rank>=roles.indexOf(model.info.make.atLeast[field]);
    const answer=agent?call('override',{...who,source:pi}):call('make',who);
    if(allowed)assert.deepEqual(await answer,{enabled:true,disabled:[]});
    else await assert.rejects(answer,/unavailable/);
    const offered=call('offer',{role,agent});
    if(agent&&rank>=0)assert.deepEqual((await offered).slice(0,6),all);
    else await assert.rejects(offered,/unavailable/);
  }
}

const storedSwitches=async(_,id)=>(await call('stored',{id}))??undefined;
const stored=async(n,id)=>(await storedSwitches(n,id))?.enabled;
const withTicks=(ref,tick)=>ref[tick];
async function server(){
  const store={
    clear:({subagentTools:id})=>call('remove',{id}),
    set:({enabled:on})=>call('set',{on,locked:true}).catch(e=>{
      assert.match(e.message,/unavailable/);
      throw Object.assign(e,{code:'forbidden'});
    })
  };
  async function hold(person,_,id,fn){
    const role=person.role,request={role,id};
    const row=await call('read',request);
    const ref={enabled:{value:row.enabled},disabled:{value:row.disabled}};
    const update=value=>{ref.enabled.value=value.enabled;ref.disabled.value=value.disabled;};
    ref.set=async({enabled:on})=>update(await call('set',{...request,on}));
    ref.switchTool=async({on})=>ref.disabled.value=await call('manage',{...request,on});
    await call('panel',request);
    const html=await call('html');
    return fn({read:ref,edit:html.includes('data-disabled')?undefined:ref},context);
  }
  const people=new Map();
  const world=async()=>({
    pi,host:{get:async()=>store},close:noop,world:{runs:()=>0},holding:hold,workspace:id,
    async person(person){const p={person,role:'editor'};people.set(person,p);return p;},
    async role(_,__,{person},role){people.get(person).role=role;},
    async thingIn(id,_,input){await call('make',{id,...input});return id;},
    things:{remove:({thing:id})=>call('remove',{id})}
  });
  const valueHooksOf=async()=>({
    read:async id=>({enabled:(await call('read',{id})).enabled}),
    async apply(id,{enabled:on}){
      if(on===undefined)return {};
      await call('set',{id,on});
      return {enabled:{kind:'written'}};
    }
  });
  const server=test('server');
  await cases('server',part(server,'describe("the subagent tools on','describe("Pi'),{
    world,storedSwitches,stored,withTicks,valueHooksOf,SubagentToolsStore:store
  },5);
  // The file watcher and owner are synthetic. Replay the supplied value
  // and lock in order, then try a real locked V writer.
  const host={registry:async()=>({value:{dataDir:dir}}),get:async()=>store,
    root:async fn=>fn({get:async()=>{
      await call('panel',{role:'admin',locked:true});
      return {edit:(await call('html')).includes('data-disabled')?undefined:{}};
    }})};
  await cases('file policy',part(server,'describe("Pi'),{
    ROOT:dir,join,ServerRuntime:{},owner:async()=>({person:'owner',name:'Owner'}),
    SubagentToolsStore:store,testPlugin:async()=>({host,close:noop}),withTicks,stored,
    thingsStore:async()=>({pi}),isChordError:e=>e.code==='forbidden',
    writeFile:async(_,json)=>{
      const policy=JSON.parse(json).kinds[Kind.name];
      assert.equal(policy.lock,true);
      await call('set',{on:policy.value.enabled});
    },lockedOn:noop
  },1);
}

async function agents(){
  const h={workspace:'local'},things=new Map(),parents=new Map(),levels=new Map();
  let nearest;
  const role=id=>levels.get(id)??'editor';
  const fresh=async level=>{
    nearest=pi;things.clear();parents.clear();levels.clear();
    levels.set(pi,level);levels.set(h.workspace,level);
    parents.set(h.workspace,pi);things.set(pi,pi);
  };
  const actions=SUBAGENT_ACTIONS.map(subagentTool);
  const offer=()=>call('offer',{agent:true,id:nearest,nearest,role:role(nearest)});
  const managing=async()=>(await offer()).filter(x=>!actions.includes(x)).sort();
  const offered=async()=>{
    const current=await offer();
    const n=actions.filter(x=>current.includes(x)).length;
    return n===actions.length?true:n>0?'some':false;
  };
  const {APPLIES}=evaluate(part(sub('agent-tools'),'const APPLIES:','/**'),{},'{APPLIES}');
  async function make({workspace=h.workspace,...input}){
    const source=things.get(parents.get(workspace))??pi;
    await call('override',{id:workspace,source,agent:true,nearest,role:role(workspace),...input});
    things.set(workspace,workspace);
    const here=workspace===h.workspace;
    if(here)nearest=workspace;
    return {thing:workspace,applies:here?APPLIES.last:'elsewhere'};
  }
  const tools={
    [subagentTool('make')]:make,
    [subagentTool('switch')]:({thing:id,tool,on})=>call('switch',{agent:true,id,role:role(id),nearest,tool,on}),
    [subagentTool('config')]:({thing:id})=>call('config',{agent:true,id,role:role(id),nearest})
  };
  async function script(code){
    // Only the code literals from the reviewed Git object. Names above
    // are fixed synthetic ids. Refusal wording comes from the Pi harness.
    try{return await Function('tools','"use strict";return (async()=>{'+code+'})();')(tools);}
    catch(e){
      assert.match(e.message,/unavailable/);
      let problem=e;
      if(code.includes('__switch('))problem=mayNot(nearest,'edit',new Set(['read']),ROLE_FIX);
      if(code.includes('__make('))problem=await mayNotMake({info:{value:{workspace:h.workspace}}},
        Kind,{get:async()=>({policies:{value:{}},kinds:{value:{[Kind.name]:model.info}},workspaceKinds:{value:{}}})});
      return {error:String(problem)};
    }
  }
  await cases('agent tools',part(test('agent-tools'),'describe("the subagent tools','/**\n * Puts'),{
    pi,h,fresh,managing,offered,script,switchPi:on=>call('set',{on}),managePi:on=>call('manage',{on}),
    manage:(id,_,on)=>call('manage',{id,on}),placeBelow:async(parent,id)=>{parents.set(id,parent);return id;},
    by:{},agents:noop,store:{setRole:async({workspace,role})=>levels.set(workspace,role)},
    t:{host:{root:fn=>fn({get:noop})}},Things:{},
    makeThing:async(_,__,{workspace:id,input})=>{await call('make',{id,...input});things.set(id,id);}
  },5);
}

// The event bridge below is test-only. Keep the same nodes mounted so
// Pi's focus, pending and retry assertions observe the same controls.
async function pageSuite(){
  const file=source('plugins/subagents/test/switch.test.tsx');
  const {transformSync}=integration('esbuild');
  const {code}=transformSync(part(file,'/** The switch as shown:'),{loader:'tsx',jsxFactory:'element',target:'es2022'});
  const sizes=evaluate(source('src/api/v1/testing/browser.ts').split('\n')
    .filter(line=>/^export const (DESKTOP|PHONE):/.test(line)).join('\n'),{},'{DESKTOP,PHONE}');
  const layout=(await readFile('test/integration/subagents/panel.html','utf8'))
    .replace('{{logo}}','data:image/svg+xml;base64,'+(await readFile('docs/vroom/brand/vroom.svg')).toString('base64'));
  const browser=await integration('playwright').chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  try{
    for(const [look,viewport] of Object.entries(sizes)){
      const {width,height,phone}=viewport;
      const page=await browser.newPage({viewport:{width,height},isMobile:phone,hasTouch:phone});
      const errors=[];
      page.on('pageerror',e=>errors.push(e.message));
      await page.route('**/*',request=>request.abort());
      await page.exposeFunction('command',async (op,data)=>{
        if(op==='init'){
          await launch();
          await call('make',data);
          return;
        }
        return call(op,data);
      });
      await page.setContent(layout);
      const result=await page.evaluate(async({code,sizes,look})=>{
        const tests=[],context={},team='team',tools='pi',SubagentToolsKind={name:'pi.subagents.tools'};
        function it(title,fn){
          const label=title.endsWith('(phone)')?'PHONE':'DESKTOP';
          if(label===look)tests.push({title,fn});
        }
        const assert={
          ok(v,reason){if(!v)throw Error(reason||'failed assertion');},
          equal(a,b,reason){if(a!==b)throw Error(reason||String(a)+' !== '+String(b));},
          deepEqual(a,b,reason){assert.equal(JSON.stringify(a),JSON.stringify(b),reason);}
        };
        const waitFor=async fn=>{
          const start=performance.now();
          for(;;){
            try{return await fn();}catch(error){
              if(performance.now()-start>3500)throw error;
              await new Promise(resolve=>setTimeout(resolve,10));
            }
          }
        };
        const form=document.querySelector('form');
        form.onsubmit=e=>e.preventDefault();
        const byRole=role=>[...document.querySelectorAll('[role="'+role+'"],'+role)];
        const getByRole=(role,{name}={})=>{
          const item=byRole(role).find(item=>{
            const title=item.firstChild.textContent;
            return !name||(typeof name==='string'?name===title:name.test(title));
          });
          assert.ok(item,'missing '+role);
          return item;
        };
        function show(html){
          const old=[...form.querySelectorAll('button')];
          const doc=new DOMParser().parseFromString(html,'text/html');
          for(const button of doc.querySelectorAll('button')){
            const current=old.find(item=>item.name===button.name);
            if(!current)continue;
            for(const attr of [...current.attributes])current.removeAttribute(attr.name);
            for(const {name,value} of button.attributes)current.setAttribute(name,value);
            current.innerHTML=button.innerHTML;
            button.replaceWith(current);
          }
          form.replaceChildren(...doc.body.children);
          assert.ok(document.documentElement.scrollWidth<=innerWidth,'panel overflow');
        }
        const Part='part',AddThing='add',element=(type,props)=>({type,...props});
        let last;
        async function open(viewport,enabled,ticks,manage=true,beforeManage){
          assert.equal(innerWidth,viewport.width);
          await command('init',{enabled,disabled:manage?[]:['manage']});
          const errors=[],log={calls:[]},pending=[],held=[];
          form.replaceChildren();
          let gate=false,adding=false;
          const finish=async (tool,op)=>{
            show(await command(op,{tool}));
            if(tool==='make')log.calls.push({method:'makeThing',args:{input:await command('read',{id:'local'})}});
          };
          const safe=fn=>{
            const job=fn().catch(e=>errors.push(e.message));
            pending.push(job);
          };
          const click=async button=>{
            assert.ok(!button.disabled);
            button.click();
            const tool=button.name,on=button.value==='true';
            if(adding&&tool!=='make'){
              show(await command('pick',{tool,on}));
              return;
            }
            show(await command(adding?'submit':'start',{tool,on}));
            if(!adding)log.calls.push(tool==='manage'?{method:'switchTool',args:{tool,on}}:{method:'set',args:{enabled:on}});
            if(gate){held.push(tool);return;}
            if(tool==='manage'&&beforeManage){
              safe(async()=>{
                let op='apply';
                try{await beforeManage();}catch{op='cancel';}
                await finish(tool,op);
              });
            }else await finish(tool,'apply');
          };
          last={errors,log,user:{click},screen:{getByRole,getAllByRole:byRole,findByRole:(...args)=>waitFor(()=>getByRole(...args))},
            render({type,readOnly}){
              adding=type===Override;
              safe(async()=>{
                await command(adding?'form':'panel',{role:ticks.includes('edit')?'editor':'viewer',
                  read_only:!!readOnly,hidden:ticks.length===0});
                show(await command('html'));
              });
            },frames:{gate(){gate=true;},held:()=>held,release(){
              gate=false;
              safe(async()=>{for(const tool of held.splice(0))await finish(tool,'apply');});
            }},done:async()=>{await Promise.all(pending);assert.deepEqual(errors,[]);}
          };
          return last;
        }
        const deps={...sizes,assert,open,it,describe:(_,fn)=>fn(),waitFor,element,context,team,tools,SubagentToolsKind,Part,AddThing};
        const Override=Function(...Object.keys(deps),'"use strict";\n'+code+'\nreturn Override;')(...Object.values(deps));
        for(const {title,fn} of tests){
          try{await fn();await last.done();}catch(e){throw Error(title+' — '+e.message+' '+JSON.stringify(last?.errors));}
        }
        return tests.length;
      },{code,sizes,look});
      assert.equal(result,phone?2:8);
      assert.deepEqual(errors,[]);
      console.log('V panels in Chromium',look,result);
      count+=result;
      await page.close();
    }
  }finally{await browser.close();}
}

// Exercise a held offer against both gates. Pi owns the wording and
// reference watch. The native host independently admits or denies each call.
async function gates(){
  let live,resolveLoading;
  const until=async(state,ok)=>{
    if(ok(state.value))return state.value;
    if(state.value.kind==='loading'){
      state.value={kind:'live'};
      return state.value;
    }
    return new Promise(resolve=>{resolveLoading=resolve;});
  };
  const upstream=evaluate(sub('tool-gate'),{withTicks,forbidden,until},'gatedTool');
  const RAN={name:subagentTool('spawn'),execute:async()=>({structuredOutput:{}})};
  const n={async reload(){
    await call('state',{name:'loading'});
    live.state.value={kind:'loading'};
    resolveLoading(live.state.value);
  }};
  const switchTo=async on=>{
    const result=await call('set',{on});
    live.use.enabled.value=result.enabled;
  };
  async function holding(fn){
    live={state:{value:{kind:'live'}},use:{enabled:{value:true}}};
    await call('offer',{agent:true});
    try{return await fn({thing:pi,ref:live},context);}
    finally{live.state.value={kind:'ended'};await call('state',{name:'ended'});}
  }
  const gatedTool=(tool,held,effective)=>{
    const original=upstream(tool,held,effective);
    return {async execute(){
      if(!effective(held.thing))await call('state',{name:'moved'});
      const [a,b]=await Promise.allSettled([original.execute({},null,context),call('invoke',{tool:tool.name})]);
      assert.equal(a.status,b.status);
      if(a.status==='rejected'){assert.match(b.reason.message,/unavailable/);throw a.reason;}
      assert.deepEqual(a.value.structuredOutput,b.value);
      return a.value;
    }};
  };
  await cases('call-time gates',part(test('tool-gate'),'const call ='),{
    n,holding,switchTo,withTicks,until,gatedTool,RAN
  },5);
}

async function models(){
  // Model responses, the main transcript and provider labels are test
  // fixtures. Child model resolution, registration and turns run in V.
  const file=test('models');
  const checkModel=evaluate(part(source('plugins/sessions/choice-checks.ts'),
    'export async function checkModel(','/**'),{
    SessionModels:{},messages:{message:id},listOffers:(_,m)=>m.model==='faux-thinking',forbidden
  },'checkModel');
  let session;
  const sessionWith=async(main,other)=>{
    const root=await newRoot();
    await launch(root);
    await call('make');
    session={root,main:main('Other'),other,current:'faux-1',entries:[],reviews:[]};
    return {session,other:'Other'};
  };
  const restart=async()=>{await launch(session.root);return {restart};};
  const entry=(text,model,role='assistant')=>({model:[{role,model,isError:role==='toolResult',content:[{type:'text',text}]}]});
  const send=async(s,text,child)=>{
    const request=JSON.parse(s.main[0].code.match(/\((\{.*\})\);$/)[1]);
    let answer;
    try{
      answer=await call(child?'again':'model',{name:request.name,task:child?text:request.task,
        current:s.current,model_id:request.model?.model,answer:s.main[1],other:s.other[child?1:0]??s.other[0]});
    }catch(e){
      assert.match(e.message,/Subagent unavailable/);
      const denial=await checkModel({root:fn=>fn({get:noop})},'room',request.model,context)
        .then(()=>null,error=>error);
      assert.ok(denial);
      s.entries.push(entry(denial.message,s.current,'toolResult'));
    }
    if(answer){
      // The run becomes idle. Its outbound report carries "answered".
      assert.equal(answer.state,'idle');
      s.reviews.push(entry(answer.text,answer.agent.model));
    }
    if(!child)s.entries.push(entry(s.main[1],s.current));
  };
  const registry=()=>call('registry');
  const subagent=async(_,name)=>{
    const row=(await registry()).find(r=>r.name===name);
    assert.ok(row);
    return row.id;
  };
  const entriesOnce=async(s,child,ready)=>{
    const entries=child?s.reviews:s.entries;
    assert.ok(ready(entries));
    return entries;
  };
  await cases('model choice','let t={restart};\n'+part(file,'function answers(','/** Switches')+
    part(file,'describe("a subagent'),{
      sessionWith,send,entriesOnce,subagent,restart,ids:{model:id},callAnswer:(_,args)=>args,
      asOwner:fn=>fn(context),agentOf:async()=>({settings:{value:{rows:await registry()}}}),
      switchMain:async(s,choice)=>{s.current=choice.model;}
    },4);
}

async function cards(){
  const words=evaluate(sub('card-words'),{SUBAGENTS_NAMESPACE:agentKind(Kind.name),messages:{message:key=>({key})}},'wordsOf');
  const requests=[];
  const wordsOf=card=>{
    const value=words(card);
    requests.push({card,value});
    return value;
  };
  await cases('transcript card',test('card'),{wordsOf,subagentTool},1);
  assert.equal(requests.length,6);
  for(const action of [...SUBAGENT_ACTIONS,'config']){
    for(const args of [{kind:'object',value:{name:'a',archive:true}},{kind:'cut',text:'{"to":"pair","message":"…'},
      {kind:'cut',text:'{"name":"odd…'},{kind:'object',value:{}}]){
      wordsOf({name:subagentTool(action),args});
    }
  }
  for(const {card:{name:tool,args},value} of requests){
    const read=await call('card',{tool,args:args.kind==='object'?args.value:args.text});
    assert.deepEqual([read.verb,read.running,read.name],[value.verb.key,value.running.key,value.name]);
  }
  console.log('Transcript labels',requests.length);
}

async function recovery(){
  const root=await newRoot();
  await launch(root);
  await call('make');
  await call('offer',{agent:true});
  await call('queue');
  await call('set',{on:false});
  await assert.rejects(call('invoke',{tool:subagentTool('spawn')}),/unavailable/);
  await launch(root);
  assert.equal((await call('stored')).enabled,false);
  assert.deepEqual(await call('resume'),[]);
  await launch(root);
  assert.deepEqual(await call('ack'),[]);
  await call('set',{on:true});
  const samples=await call('bench',{agent:true});
  assert.equal(samples.length,100);
  samples.sort((a,b)=>a-b);
  console.log('Admission in microseconds (100 calls after 10 warmups), median and p95',
    samples[49]/1000,samples[94]/1000);
}

try{
  if(!process.env.SUBAGENT_SESSION){
    execFileSync('.tools/v/v',['-cc','gcc','-o',exe,'test/integration/subagents'],{stdio:'inherit'});
  }
  await contract();
  await server();
  await agents();
  await gates();
  await cards();
  await models();
  await recovery();
  await pageSuite();
  assert.equal(count,34);
  console.log('Pinned Pi callbacks passed',count);
}finally{
  try{await run?.close();}finally{await rm(dir,{recursive:true,force:true});}
}
