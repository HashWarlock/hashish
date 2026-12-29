// Exercise Pi's pageWorld and storeWrites with a local Things adapter.
// The only browser context is blank, with all requests denied.
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';
import {createRequire} from 'node:module';

function load(source,bindings,expose) {
  const js=stripTypeScriptTypes(source.replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+js+'\nreturn {'+expose+'}')( ...Object.values(bindings));
}

export async function compareWorld(files,withBrowser) {
  const [world,tools,tests,kind,contract,identity]=files;
  const ctx={},root='root',name='Anna';
  const {BY}=load(kind.split('\n').find(l=>l.startsWith('export const BY:')),
    {ids:{plugin:s=>s}},'BY');
  const cast=contract.slice(contract.indexOf('export function asThing('),contract.indexOf('\n}',contract.indexOf('export function asWorkspace('))+2);
  const {asThing,asWorkspace}=load(cast,{},'asThing,asWorkspace');
  const {owner}=load(identity.slice(identity.indexOf('export function owner('),
    identity.indexOf('\n}',identity.indexOf('export function owner('))+2),{ThingsStore:{}},'owner');
  const results=[];
  let browserPage;
  async function start(role,redemption='made',plugins=['fixture']) {
    const writes=[],paths=[];
    let closed=false;
    const store={pi:'pi',async machineOwner(){return {person:root,name:'Owner'}}};
    const answers={createPerson:({name})=>name==='Leo'?'leo':'anna',
      makeWorkspace:({name})=>name==='Team'?'team':'child',
      make:()=>'notes',makeGroup:()=>'ops',
      createInvite:()=>({link:'test.invite',invite:'test'}),
      redeemInvite:()=>({kind:redemption,person:'visitor'}),
      workspace:id=>id==='child'?{workspace:id}:undefined,
      rename:()=>null,renameWorkspace:()=>null,setRole:()=>null,unsetRole:()=>null,setSwitch:()=>null};
    for(const [method,answer] of Object.entries(answers)) store[method]=async(args,c)=>{
      assert.equal(c,ctx);
      const result=answer(args);
      writes.push({method,args:JSON.stringify(args),reply:JSON.stringify(result??null)});
      return result;
    };
    const server={host:{root:run=>run({get:async()=>store})}};
    const bindings={owner,asThing,asWorkspace,BY,context:ctx,Place:{name:'pi.test-places.place'},
      TEST_PLACES:'test-places',DESKTOP:{},thingsStore:async(host,c)=>{
        assert.equal(c,ctx);assert.equal(host,server.host);return store;
      },
      openPage:async(options,c)=>{
        assert.equal(c,ctx);
        assert.deepEqual(options.leaveOut,['chrome','home','onboarding']);
        assert.deepEqual(options.plugins,[...plugins,'test-places']);
        const signed=await options.as(server,c);
        return {server,signed,async open(path){
          paths.push(path);
          if(browserPage)await browserPage.load();
        },browser:browserPage,async close(){closed=true}};
      }};
    const {pageWorld}=load(world.slice(world.indexOf('export function storeWrites(')),bindings,'pageWorld');
    const create=()=>pageWorld({plugins,...(role==='editor'?{}:{as:role})});
    if(redemption!=='made'){
      await assert.rejects(create,/a guest invite redeemed as/);
      return {role,redemption,person:'',writes,paths};
    }
    const w=await create();
    assert.equal(w.team,'team');assert.equal(w.pi,'pi');
    assert.equal(w.page.signed.name,name);
    assert.equal(w.party.person,w.page.signed.person);
    if(browserPage)return w;
    await w.probe('settings');
    await w.probe('list',{w:'child',q:'R&D + 10% / 東京~',empty:''});
    if(role==='editor'){
      const thing=await w.thing('Notes',{kind:'test.note'});
      const workspace=await w.workspace('Sprint',w.team);
      const person=await w.person('Leo',workspace);
      await w.group('Operations');
      await w.role({kind:'person',person},'none',{thing});
      await w.role({kind:'person',person},undefined,{thing});
      await w.hide({kind:'thing',thing});
      await w.rename(thing,'Archive');
      await w.rename(workspace,'Review');
    }
    await w.close();assert.ok(closed);
    return {role,redemption,person:w.party.person,writes,paths};
  }
  for(const role of ['owner','guest','viewer','participant','editor','admin'])results.push(await start(role));
  for(const refused of ['joined','refused','asks'])results.push(await start('guest',refused));
  if(!withBrowser)return {results};
  const {chromium}=createRequire(import.meta.url)('playwright');
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  try{
    const page=await browser.newPage({serviceWorkers:'block'});
    const requests=[];
    await page.route('**/*',route=>{requests.push(route.request().resourceType());return route.abort()});
    const attributes=[];
    browserPage={
      async call(op,{source}) {
        assert.equal(op,'Page.addScriptToEvaluateOnNewDocument');
        await page.addInitScript({content:source});
      },
      async load(){await page.goto('about:blank')},
      async evaluate(expr){
        const value=await page.evaluate(expr);
        if(Array.isArray(value))attributes.push([...value].sort());
        return value;
      },
    };
    const callbacks=[];
    const {recordAttribute,attributeValues}=load(tools.slice(tools.indexOf('export async function recordAttribute('),
      tools.indexOf('/** A history call the page made.')),{},'recordAttribute,attributeValues');
    load(tests.slice(tests.indexOf('describe(')),{assert,recordAttribute,attributeValues,
      THINGS_PROBE:'test/plugins/things-probe',BROWSER_SKIP:false,
      pageWorld:({plugins})=>start('editor','made',plugins),
      describe:(_name,opts,run)=>{assert.equal(opts.skip,false);run()},it:(_name,run)=>callbacks.push(run)},'');
    assert.equal(callbacks.length,1);
    await callbacks[0]();
    await page.evaluate(()=>{
      const row=document.createElement('div');
      row.innerHTML='<i data-probe-value="child"></i>';
      row.dataset.probeValue='hidden';document.body.append(row);row.remove();
    });
    await attributeValues({browser:browserPage},'data-probe-value');
    await browserPage.load();
    await attributeValues({browser:browserPage},'data-probe-value');
    assert.deepEqual(attributes,[['a','b','c'],['a','b','c','child','hidden'],[]]);
    assert.deepEqual(requests,[]);
    return {results,attributes};
  }finally{await browser.close()}
}
