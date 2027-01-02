// Browser boundary for the pinned reader cases. All TypeScript comes
// from the reviewed Pi revision. Only this harness can evaluate callbacks.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {buildSync,transformSync} from 'esbuild';
import {chromium,firefox,webkit} from 'playwright';

const here=fileURLToPath(new URL('.',import.meta.url));
const asset=name=>readFileSync(new URL('../../hashish/internal/canvas/'+name+'.js',import.meta.url),'utf8');
function compile(ts){
  const text=ts.replace(/^import [^;]+;/gm,'').replace(/^export /gm,'');
  const code=transformSync(text,{loader:'tsx',jsxFactory:'createElement',target:'es2022'}).code;
  assert.doesNotMatch(code,/\bimport\s*[('"{}]|\brequire\s*\(/);
  return code;
}
function part(text,begin,end){
  const start=text.indexOf(begin),stop=text.indexOf(end,start);
  assert.ok(start>=0&&stop>start);
  return text.slice(start,stop);
}

export async function replay(path,store){
  const engine=process.env.HASHISH_READER_ENGINE||'chromium';
  const browser=await {chromium,firefox,webkit}[engine].launch(
    engine==='chromium'?{executablePath:process.env.CHROMIUM_PATH}:{});
  try{
    const page=await browser.newPage({serviceWorkers:'block'});
    const errors=[];
    page.on('pageerror',error=>errors.push(error.message));
    await page.route('**/*',route=>route.abort());
    await page.exposeFunction('persist',store);
    const vroom=asset('vroom');
    const react=buildSync({stdin:{contents:"export * from 'react'; export {createRoot} from 'react-dom/client';",
      resolveDir:here},define:{'process.env.NODE_ENV':'"production"'},bundle:true,write:false,
      format:'iife',globalName:'Hooks'}).outputFiles[0].text;
    await page.addScriptTag({content:react});
    for(const name of ['tiling','viewport','reader'])await page.addScriptTag({content:asset(name)});
    await page.addScriptTag({content:[
      part(vroom,'const sessionStates','const sessionFailures'),
      part(vroom,'class AnswerReader {','function pollLabel'),
      part(vroom,'class TranscriptScroll {','class RoomFollow {'),
      'Object.assign(globalThis,{AnswerReader,TranscriptScroll});',
    ].join('\n')});
    const result=await page.evaluate(run,{
      shown:compile(path('shown.ts')),anchors:compile(path('list/keep-row.ts')),
      marks:compile(path('mark-read.ts')),
      tests:['shown','keep-row','mark-read.stand-ins'].map(name=>compile(path('test/'+name+'.test.tsx'))),
    });
    assert.deepEqual(errors,[]);
    assert.equal(result.upstream.length,5);
    assert.equal(result.vroom.length,3);
    return {engine,...result};
  }finally{await browser.close();}
}

async function run({shown,anchors,marks,tests}){
  function equal(a,b,msg){
    if(a!==b)throw Error((msg||'Mismatch')+' '+JSON.stringify(a)+' vs '+JSON.stringify(b));
  }
  const assert={equal,ok:(v,m)=>equal(!!v,true,m),match:(v,re)=>equal(re.test(v),true,v),
    deepEqual:(a,b,m)=>equal(JSON.stringify(a),JSON.stringify(b),m)};
  async function waitFor(check){
    const deadline=performance.now()+12000;
    for(;;){
      try{return check();}catch(e){if(performance.now()>deadline)throw e;}
      await new Promise(resolve=>setTimeout(resolve,16));
    }
  }
  const load=(code,imports,out='undefined')=>Function(...Object.keys(imports),
    '"use strict";\n'+code+'\nreturn '+out+';')(...Object.values(imports));
  const id=x=>x,ids={workspace:id,person:id,session:id,kind:id,epochMs:id};
  const context={},MyMarks={name:'MyMarks'},ReadAt={name:'ReadAt'};
  const hooks={...Hooks,context,MyMarks,ReadAt,PageConnection:{},ids,
    useRegistry:()=>undefined,useHeld:()=>{
      const [hold,set]=Hooks.useState({kind:'loading'});
      Hooks.useEffect(()=>{set(host.failure?{kind:'failed',error:host.failure}:{kind:'ready',held:host.held});},[]);
      return hold;
    },useAction:()=>({overlap:host.overlap}),isChordError:()=>false,messageOf:id};
  const useMarkRead=load(marks,hooks,'useMarkRead');
  let host;
  function pageStandIns(){
    const root=document.body.appendChild(document.createElement('main'));
    let mounted;
    host={errors:[],log:{calls:[]},overlap:run=>run(context),held:{plain:{set:async record=>{
      host.log.calls.push({contract:MyMarks.name,record});
    }}},behavior:{failHolds(kind,message){equal(kind,MyMarks);host.failure=message;}},
    render(node){mounted=Hooks.createRoot(root);mounted.render(node);},
    close(){
      if(mounted){
        const records=host.log.calls.map(call=>call.record);
        outcomes.push({failed:!!host.failure,records});
      }
      mounted?.unmount();
      document.body.replaceChildren();
    }};
    return host;
  }
  const outcomes=[];
  async function suite(body,imports){
    const cases=[];
    let clean;
    load(body,{assert,describe:(_,fn)=>fn(),afterEach:fn=>{clean=fn;},
      it:(name,fn)=>cases.push({name,fn,clean}),ids,context,MyMarks,waitFor,pageStandIns,...imports});
    for(const test of cases){
      try{await test.fn();}finally{await test.clean?.();}
    }
    return cases.map(t=>t.name);
  }
  const upstream=[
    ...await suite(tests[0],load(shown,{},'{ShownTracker}')),
    ...await suite(tests[1],load(anchors,{},'{visibleRows,keptAt}')),
    ...await suite(tests[2],{useMarkRead,useEffect:Hooks.useEffect,createElement:Hooks.createElement}),
  ];
  assert.deepEqual(outcomes,[{failed:false,records:[{workspace:'s',row:'s',mark:'ReadAt',value:42}]},
    {failed:true,records:[]}]);
  const scroll=new TranscriptScroll();
  const vroom=[
    ...await suite(tests[0],{ShownTracker:AnswerReader}),
    ...await suite(tests[1],{visibleRows:(log,box)=>{
      for(const el of box.children)if(el.dataset.rowKey!=='edge')el.dataset.scrollRow=el.dataset.rowKey;
      return scroll.visibleRows(log,box);
    },keptAt:scroll.keptAt.bind(scroll)}),
  ];
  // The V host uses an authorized summary and a revision in place of
  // MyMarks and an epoch. Exercise both hold outcomes and a late link.
  const writes=[];
  let online=false;
  Object.defineProperty(navigator,'onLine',{configurable:true,get:()=>online});
  Object.assign(globalThis,{busy:false,dialog:{open:false},mode:'vroom',active:{},data:{},signature:'',
    canReadRooms:p=>p?.allowed===true,productFor:id=>id===product.id?product:null,
    snapshotToken:()=>'',muted:text=>Object.assign(document.createElement('span'),{textContent:text}),
    refresh:()=>{throw Error('Unexpected refresh');},tell:()=>{throw Error('Unexpected refusal');},
    request:async(tool,args,productId)=>{
      equal(tool,'vroom.seen');
      equal(productId,'dispatch');
      equal(args.id,'s');
      writes.push(args.answerRevision);
      const readRevision=Number(await persist(args.answerRevision));
      return {product:productId,id:args.id,answerRevision:42,readRevision,sessionStatus:'idle'};
    }});
  const reader=new AnswerReader();
  reader.paintMark=()=>{};
  for(const outcome of outcomes){
    const room={id:'s',product:'dispatch',revision:42,answerRevision:42,readRevision:0,sessionStatus:'idle',
      readStatusUnavailable:outcome.failed};
    globalThis.vrooms={current:room};
    globalThis.product={id:'dispatch',user:'anna',allowed:true,vrooms:[{...room}]};
    const log=document.body.appendChild(document.createElement('main'));
    log.style.cssText='height:200px;overflow:auto;width:320px';
    const answer=log.appendChild(document.createElement('article'));
    answer.textContent='Queue policy';
    const warning=reader.warning(room);
    equal(!!warning,outcome.failed);
    const start=writes.length;
    reader.watch(room,new Map([[answer,42]]),log);
    if(outcome.failed){
      equal(warning.textContent,'Read status unavailable. Refresh to retry.');
      equal(reader.target,null);
    }else{
      await waitFor(()=>equal(reader.report?.shown,42));
      equal(writes.length,0);
      // The reader scrolled away before reconnecting. Write the highest
      // already observed row, even if the element has left the scroller.
      answer.remove();
      online=true;
      reader.check();
      reader.check();
      await waitFor(()=>equal(room.readRevision,42));
      reader.check();
    }
    assert.deepEqual(writes.slice(start),outcome.records.map(r=>r.value));
    reader.clear();
    log.remove();
  }
  return {upstream,vroom,holds:outcomes.length,writes};
}
