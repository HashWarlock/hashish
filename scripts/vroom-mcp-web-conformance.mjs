// Record the assertions in Pi's file-managed web tests. This adapter
// supplies a synthetic page, never a live account. Playwright checks the
// saved expectations against the V server in test/integration/mcp-settings.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const suite=source('plugins/mcp/test/web.test.ts');
const viewports=source('src/api/v1/testing/browser.ts').split('\n')
  .filter(line=>/^export const (PHONE|DESKTOP): Viewport = /.test(line));
assert.equal(viewports.length,2);
const sizes=evaluate(viewports.join('\n'),{},'{PHONE,DESKTOP}');
const url='https://a.example/third',tests=[];
const address='[data-mcp-kept="pi"]',origin='[data-things-kept-line]';
const forbidden=['input[data-mcp-url]','[data-things-delete]','[data-things-move-open]'];
let fault='',row;
function querySelector(key){
  assert.ok(key===address||forbidden.includes(key));
  if(key===address)return {textContent:fault==='text'?'':url};
  row.absent.push(key);
  return fault===key?{}:null;
}
function pageWorld({viewport,as}){
  assert.equal(as,'owner');
  row={viewport,url,visible:[],absent:[]};
  return {
    page:{
      server:{dataDir:'test',host:{registry:()=>({value:{config:{check(){}}}})}},
      browser:{
        errors:[],screenshot(){},
        evaluate:expr=>evaluate('',{document:{querySelector}},'('+expr+')')
      }
    },
    probe(name){assert.equal(name,'settings-thing')},
    shows(key){
      assert.ok([address,origin].includes(key));
      assert.notEqual(fault,key);
      row.visible.push(key);
    },
    close(){}
  };
}
const start=suite.indexOf('describe("a server kept from');
assert.ok(start>0);
evaluate(suite.slice(start),{
  ...sizes,assert,BROWSER_SKIP:false,THINGS_PROBE:{},ServerRuntime:{},McpServerKind:{},context:{},
  within:()=>({}),thingIdFor:()=>1,SHOTS:'test',join:(...args)=>args.join('/'),pageWorld,
  describe:(_,options,body)=>body(),it:(_,body)=>tests.push(body),httpMcp:()=>({url,close(){}}),
  visible:(_,key)=>row.visible.includes(key),
  writeFile:(path,body)=>{
    assert.equal(path,'test/mcp.json');
    assert.deepEqual(JSON.parse(body),{mcpServers:{web:{url}}});
  }
});
assert.equal(tests.length,2);
const managed=[];
for(const test of tests){
  fault='';
  await test();
  assert.deepEqual(row.visible,[address,origin]);
  assert.deepEqual(row.absent,forbidden);
  managed.push(row);
  // Prove the captured assertions actually reject each incorrect page.
  for(fault of [address,origin,'text',...forbidden])await assert.rejects(test,assert.AssertionError);
}
const alias=suite.match(/textContent\.includes\("(mcp__\w+__\w+)"\)/)?.[1];
assert.equal(alias,'mcp__alias__tool');
const from=suite.indexOf('assert.ok(await w.gone("[data-mcp-details]")');
const to=suite.indexOf('await w.page.browser.screenshot',from);
assert.ok(from>0&&to>from);
const details=[];
const w={
  gone:key=>{details.push(['hidden',key]);return true},
  page:{browser:{click:key=>details.push(['activate',key])}},
  shows:key=>details.push(['visible',key])
};
await evaluate('async function run(){'+suite.slice(from,to)+'}',{assert,w,visible:(_,k)=>details.at(-1)[1]===k},'run')();
assert.deepEqual(details,[['hidden','[data-mcp-details]'],['activate','[data-mcp-details-toggle]'],['visible','[data-mcp-details]']]);
save('internal/mcpclient/testdata/pi-mcp-web.json',{alias,details,managed});
console.log('Pi MCP web: 2 managed layouts, 12 rejected mutations, alias hint and diagnostic disclosure.');
