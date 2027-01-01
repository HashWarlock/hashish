// Replay Pi's document cases on the actual V listener and the local review
// page. The adapters supply a private per-test workspace, a second writer,
// the browser harness and a textarea in place of CodeMirror.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdir,mkdtemp,readFile,rm} from 'node:fs/promises';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {setTimeout as delay} from 'node:timers/promises';
import {listener} from '../test/integration/review-listener.mjs';
import {integration} from './lib-pinned-react.mjs';
import {evaluate,source} from './lib-pinned-roam.mjs';

const {chromium}=integration('playwright');
const html=await readFile('examples/vroom/reviews/editor.html','utf8');
const views=evaluate(source('src/api/v1/testing/browser.ts').split('\n')
  .filter(line=>/^export const (PHONE|DESKTOP): Viewport =/.test(line)).join('\n'),{},'{PHONE,DESKTOP}');
const suite=name=>source('plugins/markdown-documents/test/'+name);
const root=await mkdtemp(join(tmpdir(),'vroom-reader-'));
const executable=resolve(process.env.REVIEW_LISTENER||join(root,'listener'));
let browser;

async function eventually(read,ok){
  const limit=Date.now()+15000;
  do {
    const value=await read();
    if(ok(value))return value;
    await delay(35);
  }while(Date.now()<limit);
  throw Error('Owner did not receive edit');
}

async function workspace({viewport:{width,height,phone},colorScheme='light'},actor){
  const dir=await mkdtemp(join(root,'session-'));
  const page=await browser.newPage({viewport:{width,height},isMobile:phone,hasTouch:phone,colorScheme});
  await page.route('**/*',route=>route.abort());
  page.setDefaultTimeout(15000);
  const errors=[];
  page.on('pageerror',error=>errors.push(error.message));
  const owner=listener(dir,'anna',executable);
  const readText=()=>owner.call({op:'view'});
  async function writeText({markdown}){
    const current=await readText();
    const next=await owner.call({op:'type',rev:current.revision,start:0,end:current.markdown.length,text:markdown});
    assert.equal(next.markdown,markdown);
    return next;
  }
  let peer;
  async function open({text,ticks}){
    assert.ok(!peer);
    assert.equal((await owner.call({op:'create'})).revision,1);
    await writeText({markdown:text});
    peer=listener(dir,ticks?.includes('read')?'reader':actor,executable);
    return {thing:'review'};
  }
  await page.exposeFunction('reviewCall',command=>peer.call(command));
  async function close(){
    await page.close();
    await Promise.all([owner.stop(),peer?.stop()]);
    assert.deepEqual(errors,[]);
  }
  const session=await page.context().newCDPSession(page);
  const value=code=>page.evaluate(code);
  const ref={readText,writeText,create:open};
  return {open,readText,writeText,close,tab:page,team:'billing',value,
    probe:()=>page.setContent(html),
    shows:selector=>page.locator(selector).first().waitFor({state:'visible'}),
    gone:async selector=>(await page.locator(selector).count())===0,
    page:{
      server:{host:{root:run=>run({get:async()=>ref})}},
      browser:{
        evaluate:value,wait:code=>page.waitForFunction(code),
        click:selector=>page.locator(selector).click(),
        type:(selector,text)=>page.locator(selector).fill(text),
        call:(name,args)=>session.send(name,args),
        screenshot:path=>page.screenshot({path}),
      },
    },
  };
}

async function runBrowser(){
  const cases=[];
  for(const file of ['document-view.test.ts','comments.test.ts']){
    const ts=suite(file).replace(/^const CONTENT = .*;$/m,
      'const CONTENT = `document.querySelector("[data-text-editor]")`;')
      .replaceAll('pi-markdown-documents-comments','saved-notes');
    evaluate(ts,{
      ...views,assert,join,mkdir,eventually,SHOTS:join(root,'shots'),context:{},Things:{},BY:'anna',
      DocumentKind:{contract:{}},DocumentView:{},BROWSER_SKIP:false,
      describe:(name,options,body)=>{assert.equal(options.skip,false);body();},
      it:(name,body)=>cases.push({name,body}),
      hooksWorld:look=>workspace(look,file==='comments.test.ts'?'team':'ben'),
      closeChecked:w=>w.close(),
      makeThing:(ref,kind,{input})=>ref.create({text:input.markdown}),
    });
  }
  assert.equal(cases.length,6);
  for(const {name,body} of cases){await body();console.log('PASS',name);}
}

// Preserve the five stand-in test bodies. Replacing the JSX mount markers
// actually destroys and recreates the page. No editor state is carried by JS.
async function runStandIns(){
  const ts=suite('document-view.stand-ins.test.tsx');
  const cases=stripTypeScriptTypes(ts.slice(ts.indexOf('function controls()'))
    .replace('<p>elsewhere</p>','false').replace('<Page />','true'));
  assert.equal((cases.match(/\bit\("/g)||[]).length,5);
  for(let index=0;index<5;index++){
    const w=await workspace({viewport:views.DESKTOP},'ben');
    try{
      const diagnostics=[];
      w.tab.on('pageerror',error=>diagnostics.push(error.message));
      await w.tab.exposeFunction('openDocument',w.open);
      await w.tab.exposeFunction('pageErrors',()=>diagnostics);
      await w.tab.exposeFunction('ownerText',async()=>(await w.readText()).markdown);
      await w.tab.exposeFunction('appendText',async text=>{
        await w.writeText({markdown:(await w.readText()).markdown+text});
      });
      const title=await w.tab.evaluate(async({index,cases,html})=>{
        const checks=[];
        let frame,current,errors,pending=Promise.resolve();
        const doc=()=>frame?.contentDocument;
        const selectors={
          querySelector:selector=>doc()?.querySelector(selector)??null,
          querySelectorAll:selector=>doc()?.querySelectorAll(selector)??[],
        };
        function render(show){
          frame?.remove();
          frame=undefined;
          if(!show)return;
          frame=document.createElement('iframe');
          frame.srcdoc=html;
          document.body.append(frame);
        }
        const assert={
          ok(value,message){if(!value)throw Error(message||'Expected truthy value');},
          match(value,re,message){this.ok(re.test(value),message||'Expected '+re+', got '+value);},
          equal(a,b,message){this.ok(a===b,message||'Expected '+b+', got '+a);},
          deepEqual(a,b){this.equal(JSON.stringify(a),JSON.stringify(b));},
        };
        async function waitFor(check){
          const limit=performance.now()+15000;
          for(;;){
            await pending;
            current=await window.ownerText();
            errors=await window.pageErrors();
            try{return check();}
            catch(error){if(performance.now()>=limit)throw error;}
            await new Promise(resolve=>setTimeout(resolve,40));
          }
        }
        async function openView(options){
          await window.openDocument(options);
          render(true);
          return {
            owner:{
              type:text=>{pending=window.appendText(text);},
              state:{text:{text:{toString:()=>current}}},
            },
            page:{render,get errors(){return errors;},user:{async click(button){
              await waitFor(()=>assert.ok(button&&!button.disabled));
              button.click();
            }}},
          };
        }
        async function editor(){
          const field=selectors.querySelector('[data-text-editor]');
          assert.ok(field);
          return {
            state:{doc:{toString:()=>field.value}},
            dispatch({changes:{from,insert}}){
              field.setRangeText(insert,from,from,'end');
              field.dispatchEvent(new Event('input',{bubbles:true}));
            },
          };
        }
        const shownText=()=>selectors.querySelector('[data-markdown-documents-text]')?.textContent??'';
        Function('describe','it','assert','document','openView','waitFor','editor','shownText',
          '"use strict";let view;\n'+cases)((name,run)=>run(),(name,run)=>checks.push({name,run}),
            assert,selectors,openView,waitFor,editor,shownText);
        await checks[index].run();
        return checks[index].name;
      },{index,cases,html});
      console.log('PASS',title);
    }finally{await w.close();}
  }
}

try{
  if(!process.env.REVIEW_LISTENER){
    execFileSync('.tools/v/v',['-cc','gcc','-o',executable,'examples/vroom/reviews'],{stdio:'inherit'});
  }
  browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  await runBrowser();
  await runStandIns();
}finally{
  await browser?.close();
  await rm(root,{recursive:true,force:true});
}
