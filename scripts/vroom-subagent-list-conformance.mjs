// Replay unmodified Pi callback bodies against a temporary V deployment.
// The host, worker inputs and browser events are stand-ins. V serves
// the list, summary, command choices, opened IDs and each archive.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {integration} from './lib-pinned-react.mjs';
const part=(s,a,b)=>{
  const i=s.indexOf(a),j=b?s.indexOf(b,i+1):s.length;
  assert.ok(i>=0&&j>i,a);
  return s.slice(i,j);
};
const dir=await mkdtemp(join(tmpdir(),'vroom-subagent-list-'));
const exe=resolve(process.env.SUBAGENT_LIST_SESSION||join(dir,'session'));
const noop=()=>{};
let run,chrome;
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

const path='test/integration/subagent_list';
const plugin=file=>source('plugins/subagents/'+file);
const test=file=>plugin('test/'+file+'.test.tsx');
const sizes=evaluate(source('src/api/v1/testing/browser.ts').split('\n')
  .filter(line=>/^export const (DESKTOP|PHONE):/.test(line)).join('\n'),{},'{DESKTOP,PHONE}');
const layout=(await readFile(path+'/panel.html','utf8'))
  .replace('{{logo}}','data:image/svg+xml;base64,'+(await readFile('docs/vroom/brand/vroom.svg')).toString('base64'));
const bridge=(await readFile(path+'/bridge.mjs','utf8')).replace('export function','function');
const standalone=source('test/agent-stand-in.ts');
const agentFunctions=['reportedRow','withSubagents'].map(name=>
  part(standalone,'export function '+name,'\n}')+'\n}').join('\n').replace(/^export /gm,'');
const menu=source('test/command-menu-rows.ts');
const menuHelpers=['menuRows','pickRow'].map(name=>
  part(menu,name==='menuRows'?'export function menuRows':'export async function pickRow','\n}')+'\n}')
  .join('\n').replace(/^export /gm,'');
function compile(suite){
  const text=test(suite);
  const commands=suite==='conversation-commands';
  const ts=agentFunctions+'\n'+(commands?menuHelpers+'\nconst rows=menuRows,pick=pickRow;\n':'')+
    part(text,commands?'const PI =':'const pi =');
  return integration('esbuild').transformSync(ts,{loader:'tsx',jsxFactory:'element',jsxFragment:'Fragment',target:'es2022'}).code;
}

async function browserPage({width,height,phone},scheme='light'){
  const page=await chrome.newPage({viewport:{width,height},isMobile:phone,hasTouch:phone,colorScheme:scheme});
  const errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',route=>route.request().url()==='https://vroom.invalid/review'?
    route.fulfill({contentType:'text/html',body:layout}):route.abort());
  await page.exposeFunction('command',call);
  await page.goto('https://vroom.invalid/review');
  await page.addScriptTag({content:bridge+'\nwindow.host=mountList();'});
  return {page,errors};
}

async function standIns(suite,n){
  const {page,errors}=await browserPage(sizes.DESKTOP);
  await page.exposeFunction('restart',()=>launch());
  try{
    const passed=await page.evaluate(async({code,suite})=>{
      const tests=[],identity=x=>x,noop=()=>{},context={},ids={workspace:identity,epochMs:identity,conversation:identity,kind:identity};
      const assert={
        ok(v,reason){if(!v)throw Error(reason||'failed assertion');},
        equal(a,b,reason){if(a!==b)throw Error((reason||'difference')+' '+String(a)+' !== '+String(b));},
        deepEqual(a,b,reason){assert.equal(JSON.stringify(a),JSON.stringify(b),reason);}
      };
      const waitFor=async(fn,{timeout=6000}={})=>{
        const start=performance.now();
        for(;;){
          try{return await fn();}catch(e){
            if(performance.now()-start>timeout)throw e;
            await new Promise(resolve=>setTimeout(resolve,15));
          }
        }
      };
      let before=noop,after=noop,pending;
      const element=(type,props,...children)=>({type,...props,children});
      const AgentList='AgentList',Fragment='Fragment';
      function agentsStandIn(sessions){
        const known=new Map();
        pending={sessions,ops:[],rendered:false};
        const update=op=>{
          if(!pending.rendered)pending.ops.push(op);
          else host.enqueue(async()=>{await op();await host.refresh();});
        };
        const lists=id=>({
          register(key,name){
            const k=id+'/'+key;
            if(known.get(k)===name)return;
            known.set(k,name);
            update(()=>command('register',{id,key,name}));
          },
          archive(key,archive=true){update(()=>command('external',{id,key,archive}));},
          report(rows){
            update(async()=>{
              await command('report',{id,rows});
              const main=rows.find(row=>row.conversation==='1');
              if(main)document.querySelector('main').dataset.mainRun=main.run.kind;
            });
          }
        });
        return {lists,standIns:[]};
      }
      async function pageStandIns({tree,answers}){
        await restart();
        const setup=pending;
        const state=host.make(setup.sessions[0],answers);
        for(const child of tree.children){
          const ticks=child.things[0].ticks;
          assert.ok(ticks.includes('read'));
          await command('init',{id:child.workspace,archive:ticks.includes('archive')});
        }
        return {
          errors:state.errors,log:state.log,user:host.user,
          rendered(name){return (state.rendered[name]??=[]).splice(0);},
          render(part){
            state.list=suite!=='conversation-commands'&&part.type.name!=='Bar';
            if(part.onOpen)state.open=(_,key)=>part.onOpen(key);
            if(suite==='conversation-commands'){
              for(const view of part.children){
                const control=document.createElement('button');
                control.dataset.in=view.session;
                control.addEventListener('focus',()=>{
                  state.open=(session,conversation)=>window.recordOpen(session,conversation);
                });
                document.querySelector('main').append(control);
              }
            }
            setup.rendered=true;
            host.enqueue(async()=>{
              for(const op of setup.ops)await op();
              await host.refresh();
            });
          },
          async close(){
            await host.drain();
            assert.deepEqual(state.errors,[]);
            host.stop();
          }
        };
      }
      const deps={assert,afterEach:f=>{after=f;},beforeEach:f=>{before=f;},it:(title,fn)=>tests.push({title,fn}),
        describe:(_,fn)=>fn(),ids,context,sessionOf:identity,agentOf:identity,agentsStandIn,AgentKind:{name:'agents'},
        SessionWorkspace:{name:'session'},AgentList,ROOT_CONVERSATION:'1',Fragment,element,pageStandIns,waitFor,
        sessionModels:noop,piKeysStandIn:noop,subagentsWeb:{}};
      const record=suite==='conversation-commands'?'\nwindow.recordOpen=(session,conversation)=>opened.push({session,conversation});':'';
      Function(...Object.keys(deps),'"use strict";\n'+code+record)(...Object.values(deps));
      for(const test of tests){
        try{await before();await test.fn();}
        catch(e){throw Error(test.title+' '+e.stack);}
        finally{await after();}
      }
      return tests.map(t=>t.title);
    },{code:compile(suite),suite});
    assert.deepEqual(errors,[]);
    assert.equal(passed.length,n);
    console.log('Pinned Chromium callbacks',suite,n);
  }finally{await page.close();}
}

// The original coding frame tests run through Playwright, including
// measurements in both color schemes and at both pinned viewport sizes.
async function frames(){
  const body=plugin('test/page.test.ts'),states=plugin('test/states.test.ts');
  const world=plugin('test/page-world.ts');
  const tests=[],context={},TranscriptAnswer={},ANSWER='answer';
  const asAgents=(host,_,f)=>f(host.agent,context);
  const {shown,HOSTS,make}=evaluate(part(world,'export async function crowd','/** Archives')+
    part(world,'export function shown'),{asAgents,TranscriptAnswer,context,pathTo:()=>'/review'},
    '{shown,HOSTS,make:crowd}');
  const crowd=async(w,session,count,running)=>{
    const keys=await make(w,session,count,running);
    await w.flush();
    return keys;
  };
  async function codingWorld(viewport,scheme){
    await launch();
    await call('init',{archive:true});
    const {page,errors}=await browserPage(viewport,scheme);
    await page.evaluate(()=>{window.view=host.make();});
    let serial=1;
    const lines=new Map(),names=new Map();
    const agent={async addAgent({conversation:key,name}){
      names.set(key,name);
      await call('register',{key,name});
    }};
    const writer={
      async branch(){return String(++serial);},
      async answer({conversation,at}){
        lines.set(conversation,{conversation,name:names.get(conversation),run:{kind:'idle'},
          lastActivityAt:at,model:null,location:null});
      },
      async run({conversation}){lines.get(conversation).run={kind:'busy'};}
    };
    const host={root:f=>f({get:()=>writer}),agent};
    const browser={
      errors,wait:condition=>page.waitForFunction(condition,null,{timeout:7000}),
      // Pi's browser.click uses document.querySelector, including when
      // a row contains both the opener and a separate Archive button.
      evaluate:expr=>page.evaluate(expr),click:sel=>page.locator(sel).first().click({timeout:5000}),
      history:()=>page.evaluate(()=>({index:history.length})),
      box:sel=>page.locator(sel).boundingBox(),
      async settled(sel){await page.locator(sel).waitFor({state:'visible'});await page.evaluate(()=>host.drain());},
      async screenshot(){
        const fits=await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth);
        assert.ok(fits,'horizontal overflow');
        await page.screenshot();
      },
      async call(method,data){
        if(method==='Input.dispatchKeyEvent')await page.keyboard.press(data.key);
        else if(method==='Input.insertText')await page.keyboard.insertText(data.text);
        else if(method==='Input.dispatchMouseEvent')await page.mouse.move(data.x,data.y);
        else assert.fail(method);
      }
    };
    return {
      deployFix:'session',page:{open:async()=>page.evaluate(()=>host.refresh()),browser,server:{host,errors:[]}},
      async flush(){
        await call('report',{rows:[...lines.values()]});
        await page.evaluate(()=>host.refresh());
      },
      async close(){
        try{
          assert.deepEqual(await page.evaluate(async()=>{await host.drain();return view.errors;}),[]);
          assert.deepEqual(errors,[]);
        }finally{await page.close();}
      }
    };
  }
  const crowdEnd=body.indexOf('it(`a report is Markdown');
  const section=body.slice(body.lastIndexOf('for (const viewport',body.indexOf('it(`the summary counts')),
    body.lastIndexOf('for (const viewport',crowdEnd));
  const cases=section+'\n'+part(states,'it("a subagent its worker','// The phone');
  assert.match(cases,/scales to 40 subagents/);
  evaluate(cases,{...sizes,codingWorld,ANSWER,HOSTS,SHOTS:'local',crowd,shown,assert,
    it:(title,fn)=>tests.push({title,fn}),context,asAgents,TranscriptAnswer});
  assert.equal(tests.length,8);
  for(const test of tests){
    try{await test.fn();}catch(error){console.error(test.title);throw error;}
  }
  console.log('Pinned coding frame callbacks',tests.length);
}

// Use the pinned host definitions, initial messages and original page
// callbacks. Replace only the surrounding transport and write fixtures.
// A fresh V deployment owns the grant, names, archives and result links.
async function conversationPages(suite,viewport,expected){
  const world=plugin('test/subagents-stand-ins.tsx');
  const hosts=part(world,'export const HOSTS:',"/** The page's calls").replace('export const','const');
  const messages=part(world,'subagent: async (name)','setMain: (conversation)');
  const names=part(plugin('names.ts'),'export const SUBAGENTS_NAMESPACE','\n}')+'\n}';
  const ts=[hosts,names.replace(/^export /gm,''),agentFunctions,
    'function writers(agent,conversations){let clock=Date.now();const tick=()=>++clock;return {'+messages+'};}',
    part(test(suite),'let w:')].join('\n');
  const code=integration('esbuild').transformSync(ts,{loader:'tsx',target:'es2022'}).code;
  const {page,errors}=await browserPage(viewport);
  await page.exposeFunction('restart',()=>launch());
  try{
    const passed=await page.evaluate(async({code,sizes,phone})=>{
      const cases=[],context={},ids={epochMs:x=>x};
      const assert={
        ok(v,why){if(!v)throw Error(why||'assertion');},
        equal(a,b,why){if(a!==b)throw Error((why||'difference')+' '+String(a)+' !== '+String(b));},
        deepEqual(a,b,why){assert.equal(JSON.stringify(a),JSON.stringify(b),why);}
      };
      const waitFor=async check=>{
        const start=performance.now();
        for(;;){
          try{return await check();}catch(error){
            if(performance.now()-start>5000)throw error;
            await new Promise(resolve=>setTimeout(resolve,12));
          }
        }
      };
      let after;
      async function subagentsStandIns({address,viewport}){
        assert.equal(viewport.phone,phone,'case viewport');
        assert.equal(window.innerWidth,viewport.width,'actual viewport width');
        await restart();
        const state=host.make();
        const area=address.includes('app=pi.coding.app');
        const root=document.querySelector('main'),transcript=root.querySelector('[data-transcript]');
        transcript.dataset.transcript='1';
        if(!area){
          root.removeAttribute('data-coding-session');
          root.setAttribute('data-transcript-session','');
          root.querySelector('#bar').remove();
        }
        await command('init',{archive:true});
        let serial=1;
        const lines=new Map();
        const operation=(op,data)=>host.enqueue(async()=>{
          const result=await command(op,data);
          if(area)await host.refresh();
          return result;
        });
        const agent={
          register(key,name){operation('register',{key,name});},
          archive(key,archive=true){operation('external',{key,archive});},
          report(rows){operation('report',{rows});}
        };
        const card=async({tool,args,details})=>{
          const markup=await operation('card',{tool,args,details});
          transcript.insertAdjacentHTML('beforeend',markup);
        };
        const conversations={
          writes:{
            async branch(){return String(++serial);},
            async input({text,author,conversation}){
              if(conversation){lines.set(conversation,{input:text});return;}
              const key=author.conversation;
              const markup=await operation('message',{key,name:author.name,report:text,area,...lines.get(key)});
              transcript.insertAdjacentHTML('beforeend',markup);
            },
            async answer({conversation,text}){
              if(conversation)lines.get(conversation).answer=text;
              else transcript.append(document.createTextNode(text));
            },
            call:card
          },
          probe:{async script({calls}){
            for(const {name,args} of calls)await card({tool:name,args});
          }}
        };
        return {
          agent,conversations,...writers(agent,conversations),
          page:{errors:state.errors,log:state.log,user:host.user,back:()=>history.back(),
            history:{get url(){return location.href;},get index(){return history.state.index;}}},
          setMain(key){
            host.enqueue(async()=>{
              transcript.dataset.transcript=await command('main',{key});
              await host.refresh();
            });
          },
          async close(){
            await host.drain();
            assert.deepEqual(state.errors,[]);
            assert.ok(document.documentElement.scrollWidth<=innerWidth,'horizontal overflow');
            host.stop();
          }
        };
      }
      const deps={...sizes,context,assert,ids,waitFor,subagentsStandIns,
        ROOT_CONVERSATION:'1',BACKGROUND_CONTEXT:context,PI:'pi',P3:'atlas',DEPLOY_FIX:'session',
        pathTo:(names,piece)=>'/'+names.join('/')+piece,describe:(_,f)=>f(),afterEach:f=>{after=f;},
        it:(title,fn)=>cases.push({title,fn})};
      const writers=Function(...Object.keys(deps),'"use strict";\n'+code+'\nreturn writers;')(...Object.values(deps));
      const done=[];
      for(const {title,fn} of cases){
        if(title.includes('phone')!==phone)continue;
        try{await fn();done.push(title);}
        catch(error){throw Error(title+' '+error.stack);}
        finally{await after();}
      }
      return done;
    },{code,sizes,phone:viewport.phone});
    assert.deepEqual(errors,[]);
    assert.equal(passed.length,expected);
    console.log('Pinned conversation callbacks',suite,viewport.width,passed.length);
  }finally{await page.close();}
}

async function recovery(){
  const saved=await newRoot();
  await launch(saved);
  await call('init',{archive:true});
  const rows=[];
  for(let i=0;i<40;i++){
    const key=String(i+2),name=['Réview logs','Review','Review rollout','Gateway owner'][i]??'agent-'+i;
    await call('register',{key,name});
    rows.push({name,conversation:key,run:{kind:i===3?'busy':'idle'},lastActivityAt:i+1,model:null,location:null});
  }
  await call('report',{rows});
  const {groupOf,byWork}=evaluate(plugin('agents.ts'),{NO_TIME:0},'{groupOf,byWork}');
  const {matchesWords,foldName,wordsOf}=evaluate(source('src/things/fold.ts'),{},'{matchesWords,foldName,wordsOf}');
  const {rankLabel}=evaluate(source('plugins/mentions/rank.ts'),{foldName,wordsOf},'{rankLabel}');
  const keys=html=>[...html.matchAll(/data-open="(\d+)"/g)].map(m=>m[1]);
  const order=byWork(rows);
  for(const query of ['','reV','Review','rVw','log re','agent-1','owner','agent-3','?','zz']){
    const filtered=order.filter(r=>matchesWords(r.name,query));
    const list=(await call('view',{list:true,query})).list;
    assert.deepEqual(keys(list),['failed','running','done'].flatMap(group=>
      filtered.filter(row=>groupOf(row)===group).map(r=>r.conversation)),query);
    const ranked=order.map(row=>({row,score:rankLabel(query,row.name)})).filter(r=>r.score>0)
      .sort((a,b)=>b.score-a.score);
    const choices=(await call('view',{menu:true,query})).choices;
    assert.deepEqual(keys(choices),ranked.map(r=>r.row.conversation),query);
  }
  console.log('List and command comparisons',20);
  const samples=await call('bench',{list:true});
  assert.equal(samples.length,100);
  samples.sort((a,b)=>a-b);
  console.log('List latency in ms, 40 children, 100 reads after 10 warmups, median and p95',
    samples[49]/1e6,samples[94]/1e6);
  await call('view',{list:true});
  assert.equal((await call('all')).conversation,'41');
  assert.equal((await call('apply')).conversation,'40');
  await launch(saved);
  await call('reopen',{archive:true});
  const restored=await call('view',{list:true,expanded:true});
  assert.match(restored.list,/data-subagents-restore="agent-39"/);
  assert.match(restored.list,/data-subagents-archive="agent-38"/);
  await call('begin',{key:'41',archive:false});
  assert.equal(await call('apply'),null);
  await launch(saved);
  await call('reopen',{archive:false});
  const viewer=await call('view',{list:true,expanded:true});
  assert.equal(keys(viewer.list).length,40);
  assert.doesNotMatch(viewer.list,/data-subagents-(restore|archive)=/);
  await assert.rejects(call('all'));
  console.log('Restart during bulk archive, restore and read-only revisit passed');
}

try{
  if(!process.env.SUBAGENT_LIST_SESSION){
    execFileSync('.tools/v/v',['-cc','gcc','-o',exe,path],{stdio:'inherit'});
  }
  chrome=await integration('playwright').chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  await standIns('list',4);
  await standIns('rows',3);
  await standIns('conversation-commands',2);
  await frames();
  for(const viewport of [sizes.DESKTOP,sizes.PHONE]){
    await conversationPages('page.stand-ins',viewport,4);
    await conversationPages('states.stand-ins',viewport,2);
  }
  await recovery();
}finally{
  try{await chrome?.close();await run?.close();}finally{await rm(dir,{recursive:true,force:true});}
}
