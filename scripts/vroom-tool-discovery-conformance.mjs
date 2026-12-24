// Node 24. Script the model's calls. Pi's own tool_search, tool task and
// generation phase decide the results, controls and next declarations.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {toolReference,runToolTurns} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if (!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tool-discovery-conformance.mjs <pi-repository> --check|--write');
const {pi,revision}=await toolReference(repo);
const search=pi.createToolSearchTool();
assert.deepEqual([search.name,search.callers,search.replay,pi.DEFAULT_TOOL_SEARCH_LIMIT],
  ['tool_search',['model'],'safe',8]);
const catalogs=[];
const counts={traces:0,searches:0,misses:0,loaded:0,reads:0,offers:0};
const ask=(query,limit)=>({name:search.name,args:limit===undefined?{query}:{query,limit}});
const read=(name,args={})=>({name,args});
const deferred=(name,description,parameters={type:'object'})=>({name,description,parameters,deferred:true});

async function compare(catalog,scenarios) {
  assert.ok(catalog.length>=1 && catalog.length<=31);
  const traces=[];
  for (const calls of scenarios) {
    const limit=Math.max(2,calls.length);
    assert.ok(limit<=4);
    // Only a separate, explicit model call can reach these read stubs.
    // Track its call ID to detect an invocation during a search turn.
    const invoked=[];
    const tools=[search,...catalog.map(tool=>({
      ...tool,replay:'safe',execute(args,api) {
        invoked.push({name:tool.name,call:api.callId});
        return {output:[{type:'text',text:tool.name+' ran'}]};
      },
    }))];
    const {offers,entries,controls}=await runToolTurns(pi,{tools,calls,limit});
    assert.equal(offers.length,calls.length+1);
    assert.deepEqual(offers[0].offered,[search.name]);
    const rows=entries.filter(entry=>entry.kind==='pi.tool-result');
    assert.equal(rows.length,calls.length);
    const explicit=[],steps=[];
    for (const [i,row] of rows.entries()) {
      const {name,args}=calls[i],control=controls[i];
      const {content,details,isError,toolCallId,toolName}=row.model[0];
      assert.ok(offers[i].offered.includes(name));
      assert.equal(toolName,name);
      assert.equal(toolCallId,'catalog_'+(i+1));
      assert.equal(isError,false);
      if (name===search.name) {
        const loaded=details.loaded;
        assert.ok(loaded.length<=(args.limit??pi.DEFAULT_TOOL_SEARCH_LIMIT));
        assert.deepEqual(control,loaded.length?{addTools:loaded}:undefined);
        assert.deepEqual(offers[i+1].added,loaded);
        assert.deepEqual(offers[i+1].offered,[...offers[i].offered,...loaded]);
        steps.push({name,args,result:{output:content,details,...(control?{control}:{})}});
        counts.searches++;
        counts.loaded+=loaded.length;
        if (!loaded.length) counts.misses++;
      } else {
        assert.equal(control,undefined);
        assert.deepEqual(offers[i+1].added,[]);
        assert.equal(content[0].text,name+' ran');
        explicit.push({name,call:toolCallId});
        steps.push({name,args});
        counts.reads++;
      }
    }
    assert.deepEqual(invoked,explicit);
    traces.push({limit,steps,offers,invoked:invoked.map(call=>call.name)});
    counts.traces++;
    counts.offers+=offers.length;
  }
  catalogs.push({catalog,traces});
}

// Pi's issue and repository examples, with only the search declaration
// initially visible. Ask for the later registration first to test order.
const issue={type:'object',properties:{number:{type:'number',description:'Issue number'}}};
await compare([
  deferred('github_get_issue','Get a GitHub issue by number',issue),
  deferred('github_list_repos','List the repositories of a user',issue),
],[
  [ask('github issue',1),read('github_get_issue',{number:42})],
  [ask('repositories',1),ask('issue',1)],
  [ask('weather forecast'),ask('weather forecast')],
  [ask('repositories',1),ask('repositories',1),ask('issue',1),ask('github')],
  [ask('github'),read('github_get_issue',{number:7}),read('github_list_repos')],
]);

// An unused definition must never become search text. Repeating a hit
// after the last tool loads searches an empty candidate set.
await compare([deferred('ledger_inspect','Inspect records',{
  type:'object',properties:{options:{$ref:'#/$defs/options'}},$defs:{
    options:{type:'object',properties:{mode:{type:'string',description:'reconciliation'}}},
    unused:{description:'forecast'},
  },
})],[
  [ask('forecast'),ask('reconciliation'),ask('reconciliation')],
  [ask('ledger'.padEnd(500,' '),1),read('ledger_inspect')],
  [ask('ledger'),ask('ledger'),read('ledger_inspect'),read('ledger_inspect')],
]);

const reads=JSON.parse(readFileSync(new URL('../hashish/internal/durable/testdata/pi-tool-call.json',import.meta.url)));
assert.equal(reads.revision,revision);
const descriptions=['Search the product catalog','Inspect a component','Build product context'];
await compare(reads.schemas.map(({name,parameters},i)=>deferred(name,descriptions[i],parameters)),[
  [ask('catalog',1),read('find',{query:'inventory'}),ask('component',1),read('inspect',{id:'component:van'})],
  [ask('prepare_context',1),ask('find',1),ask('inspect',1),read('prepare_context',{query:'dispatch'})],
  [ask('offset',1),ask('offset',1),ask('depth',1),ask('catalog',1)],
  [ask('product',2),ask('component',1),ask('product',2)],
]);

// Registration-order ties, a late exact match, all explicit limits and
// the default. Four eight-result searches exhaust the largest catalog.
const rows=Array.from({length:31},(_,i)=>deferred('item_'+(31-i),'Review records'));
await compare(rows,[
  [ask('review'),ask('review'),ask('review'),ask('review')],
  [ask('item_1',1),ask('review',2),ask('review',3),ask('review',4)],
  [ask('review',5),ask('review',6),ask('review',7),ask('review',8)],
]);
await compare(rows.slice(0,8).toReversed(),[
  [ask('review',1),ask('review',7),ask('review',8)],
  [ask('review'),ask('review')],
]);

const encode=items=>items.map(item=>'    '+JSON.stringify(item)).join(',\n');
const encoded='{"revision":'+JSON.stringify(revision)+',\n "catalogs":[\n'+catalogs.map(({catalog,traces})=>
  '  {"catalog":[\n'+encode(catalog)+'\n  ],"traces":[\n'+encode(traces)+'\n  ]}').join(',\n')+'\n ]\n}\n';
const path=new URL('../hashish/internal/toolsearch/testdata/pi-tool-discovery.json',import.meta.url);
if (mode==='--write') writeFileSync(path,encoded);
else assert.equal(readFileSync(path,'utf8'),encoded,'Pi model tool discovery changed');
console.log('Durable model tool discovery',catalogs.length,'catalogs',JSON.stringify(counts),mode);
