// Node 24. Execute the pinned Durable tool_search with a synthetic agent.
// Inputs are deferred declarations only. No model, registry or tool runs.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tool-search-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',revision+':packages/durable').trim(),projects['packages/durable'].tree);

// Load the Git blobs for Durable and the dependencies it uses for registration,
// schema references, scoring and ordering. Ignore the working tree and network.
function load(path,names,deps={}) {
  const source=git('cat-file','blob',revision+':packages/'+path+'.ts');
  const body=stripTypeScriptTypes(source,{mode:'strip'})
    .replace(/^import \{[^}]+\} from "[^"]+";/gm,'')
    .replace(/^export \{[^}]+\};/gm,'')
    .replace(/^export /gm,'');
  assert.doesNotMatch(body,/\bimport\s*[(.'"]|^\s*(?:import|export)\b/m);
  return new Function(...Object.keys(deps),'"use strict";\n'+body+'\nreturn {'+names+'};')(...Object.values(deps));
}
const names=load('codemode/src/names','toCodemodeIdentifier');
const declarations=load('codemode/src/declarations','resolveSchemaRef,describeToolOutput,renderToolSample',names);
const rank=load('codemode/src/ranking','toolSearchText,rankDocuments',declarations);
const discovery=load('codemode/src/discovery','searchCatalog',{...names,...declarations,...rank});
const schema=load('schema/src/builders','obj,opt,num,str');
const definitions=load('durable/src/harness/define','defineTool,defineExtension');
const {createToolSearchExtension,DEFAULT_TOOL_SEARCH_LIMIT}=load('durable/src/tool-search/tool-search',
  'createToolSearchExtension,DEFAULT_TOOL_SEARCH_LIMIT',{...discovery,...schema,...definitions});
const extension=createToolSearchExtension();
assert.equal(extension.name,'tool-search');
assert.equal(extension.tools.length,1);
const [search]=extension.tools;
assert.deepEqual([search.name,search.callers,search.replay,DEFAULT_TOOL_SEARCH_LIMIT],['tool_search',['model'],'safe',8]);

const catalogs=[];
const tool=(name,description,parameters={})=>({name,description,parameters,deferred:true});
let calls=0,misses=0,errors=0;
async function compare(tools,questions) {
  const cases=[];
  for (const question of questions) {
    const [query,limit]=typeof question==='string' ? [question] : question;
    const context={};
    let reads=0;
    const api={async agent(value) {
      assert.equal(value,context);
      reads++;
      return {deferred:tools};
    }};
    const item={query,limit:limit??DEFAULT_TOOL_SEARCH_LIMIT};
    calls++;
    try {
      item.result=await search.execute(limit===undefined?{query}:{query,limit},api,context);
    } catch (error) {
      assert.match(error.message,/^(?:query must not be empty|limit must be a positive integer)$/);
      assert.equal(reads,0);
      cases.push({...item,refusal:error.message});
      errors++;
      continue;
    }
    assert.equal(reads,1);
    const loaded=item.result.details.loaded;
    assert.ok(loaded.length<=item.limit);
    if (loaded.length===0) {
      assert.equal('control' in item.result,false);
      misses++;
    } else {
      assert.deepEqual(item.result.control,{addTools:loaded});
    }
    cases.push(item);
  }
  catalogs.push({tools,cases});
}

// Pi's Durable examples, with a second call after the first load. The
// supplied candidate list represents what remains deferred on that turn.
const issueNumber=schema.obj({number:schema.opt(schema.num({description:'Issue number'}))});
const issue=tool('github_get_issue','Get a GitHub issue by number',issueNumber);
const repos=tool('github_list_repos','List the repositories of a user',issueNumber);
await compare([],['issue','???','',' \t\n',[' ',0],['issue',-1],['issue',0]]);
await compare([issue,repos],[['github issue',1],['repositories',1],'issue number','user','weather forecast',
  '   GitHub    ', 'the','listIssues for the GitHub_repo','repo.issues/search:queries','\t，。!? 😀 ']);
await compare([repos],['github issue','get a GitHub issue','repositories','github_get_issue']);
await compare([issue],['issue','repositories']);

// Local JSON pointers with a reachable and an unused definition, shared
// targets, recursion, encoded segments, invalid escapes and remote URLs.
const ref=$ref=>({$ref});
const ledger=tool('ledger_inspect','Inspect records',{
  type:'object',properties:{options:ref('#/$defs/options')},$defs:{
    options:{type:'object',properties:{mode:{type:'string',description:'reconciliation'}}},
    unused:{description:'forecast'},
  },
});
const review=tool('review_period','  Review activity\r\nSecond line is searchable.  ',{
  properties:{
    range:ref('#/$defs/date~1range'),stamp:ref('#/$defs/version~0stamp'),
    format:ref('#/$defs/%E2%9C%93%20format'),other:ref('#/$defs/date%2Frange'),
    missing:ref('#/$defs/missing'),broken:ref('#/$defs/%E0%A4%A'),
    remote:ref('https://example.invalid/schema#/$defs/unused'),
  },
  $defs:{
    'date/range':{description:'fiscal period'},'version~stamp':{description:'timestamp'},
    '✓ format':{description:'currency'},'%E0%A4%A':{description:'malformed'},unused:{description:'forecast'},
  },
});
const tree=tool('outline','\n  Outline changes  \n  Find dependency paths.\n',{
  properties:{root:ref('#/$defs/node'),other:ref('#/$defs/node'),self:ref('#')},
  $defs:{node:{description:'tree node',properties:{children:{type:'array',items:ref('#/$defs/node')}}}},
});
const alternatives=tool('replay','',{
  description:'branch',properties:{entryId:{anyOf:[{description:'approval'},{oneOf:[
    {description:'receipt'},{allOf:[{description:'queue'},{items:{description:'snapshot'}}]},
  ]}]}},additionalProperties:{description:'unvisited'},
});
await compare([issue,repos,ledger,review,tree,alternatives],['forecast','reconciliation','options mode','ledger',
  'number','fiscal','timestamp','currency','malformed','missing','remote','second','tree','node children','self',
  'dependency','other','branch','entry id','approval','receipt','queue','snapshot','unvisited','record review']);

// Reading one definition through two encodings yields the same search
// text as inlining it once. Repeating the reference breaks this tie.
const aliases=tool('shared','Inspect',{
  properties:{primary:ref('#/$defs/key'),secondary:ref('#/$defs/%6bey')},
  $defs:{key:{description:'duplicate'}},
});
const inline=tool('inline','Inspect primary duplicate secondary');
for (const rows of [[aliases,inline],[inline,aliases]]) {
  await compare(rows,['duplicate','inspect','primary secondary','duplicate inspect']);
}

// An exact name or suffix, identifier boundaries, coverage ahead of term
// weights, whole local names, length normalization and repeated terms.
await compare([
  tool('mcp__github__list_issues','List issues in a repository. state open or closed'),
  tool('mcp__github__create_pull_request','Open a pull request.'),
  tool('mcp__linear__search_issues','Search Linear issues by text.'),
  tool('mcp__docs__search','Search the documentation.'),
  tool('HTTPServer','Searches queries, classes, matches, wishes, boxes and quizzes.'),
],['issue','pull requests',['search',1],'closed','kubernetes','the','未知','list issues','docs',
  'searches queries HTTPServer','http server','match','class','wish','box','quiz','documentation issue',
  'issue issue issue','text search','unknown search unknown','mcp__github__list_issues','state repository']);
await compare([
  tool('mcp__app__queue_read','Read a queued message of this thread.'),
  tool('mcp__dev-app__thread_read','Read durable state and a paginated timeline from any thread. Continue with afterPosition until hasMore is false.'),
],['thread_read','dev_app__thread_read','mcp__dev-app__thread_read','Thread_Read','read','thread','after position',
  'thread read','read thread_read state','  thread-read   ']);
await compare([
  tool('mcp__ci__status','Deploy status: last deploy, deploy log, deploy errors.'),
  tool('mcp__ci__deploy_release','Start a release of the current branch, run migrations and switch traffic.'),
],['deploy','release','deploy errors','deploy deploy deploy','deploy_release','branch traffic errors']);
await compare([
  tool('mcp__peekaboo__app','Launch, quit, focus, or switch applications by name or bundle identifier.'),
  tool('mcp__peekaboo__see','Capture the app window and describe the UI elements of the app.'),
  tool('mcp__peekaboo__window','Move, resize, or close a window of an app.'),
  tool('mcp__peekaboo__image','Take a screenshot of the screen, an app, or a window.'),
],['screenshot window','describe app','window','peekaboo app','open the peekaboo app tool','describe window',
  'close application','image','screen screenshot','app','app window','app app window']);

// The eight localized pairs from Pi's codemode ranking tests.
const localized=[
  ['搜索仓库问题','问题'],['文書を検索','検索'],['문서 검색','검색'],['ค้นหาเอกสาร','เอกสาร'],
  ['Поиск документов','документов'],['البحث عن الملفات','الملفات'],['फ़ाइल खोजें','खोजें'],
  ['Rechercher un café','cafe\u0301'],
];
await compare(localized.map(([text],i)=>tool('localized_'+i,text)),[...localized.map(pair=>pair[1]),'CAFÉ','поиск','未知']);

// Equal scores keep registration order across the default cut and a late
// exact hit still sorts ahead of every tie, even with a one-tool budget.
const ties=Array.from({length:12},(_,i)=>tool('record_'+(12-i),'Review records'));
for (const rows of [ties,ties.toReversed()]) {
  await compare(rows,['review',['review',1],['review',7],['review',8],['review',9],['review',13],
    'record_1',['record_12',1],'record_7','record review 4']);
}

const lines=items=>items.map(item=>'    '+JSON.stringify(item)).join(',\n');
const fixture='{"revision":'+JSON.stringify(revision)+',\n "catalogs":[\n'+catalogs.map(({tools,cases})=>
  '  {"tools":[\n'+lines(tools)+'\n  ],"cases":[\n'+lines(cases)+'\n  ]}').join(',\n')+'\n ]\n}\n';
const target=new URL('../hashish/internal/toolsearch/testdata/pi-tool-search.json',import.meta.url);
if (mode==='--write') writeFileSync(target,fixture);
else assert.equal(readFileSync(target,'utf8'),fixture,'Durable tool_search behavior changed');
console.log('Durable tool_search',catalogs.length,'catalogs,',calls,'calls,',misses,'empty results,',errors,'refusals',mode);

// Exercise the same extension through a synthetic registry. Pi computes
// the next declarations from each state, including when tools vanish and
// return. Only the modelTools filter is in scope. The host has already
// applied authorization and the catalog contains model-callable tools.
assert.equal(git('rev-parse','--verify',revision+':packages/chord').trim(),projects['packages/chord'].tree);
const json=load('chord/src/json','copyJson');
const ids=load('durable/src/ids','checkIdentity,idFromNumber');
const docs=load('durable/src/documents','defineDoc',{...json,...ids});
const {AgentDoc,resolveAgent,addTools}=load('durable/src/harness/agent',
  'AgentDoc,resolveAgent,addTools',{...json,...docs});
const doc=AgentDoc.definition;
assert.deepEqual([doc.kind,doc.scope,doc.history,doc.fork],['pi.agent','conversation','rewindable','asOf']);
const eager=name=>({name,description:name,parameters:{},deferred:false});
const base=[eager('alpha'),issue,repos,eager('omega'),eager(search.name)];
const returned=tool('returning','Restored after a registry change');
const registries=[base,base.filter(t=>t!==repos),[returned,...base.toReversed()],[],[...base,returned]];
const filters=[
  undefined,[],['omega','alpha'],['alpha',search.name,issue.name,issue.name,'ghost'],
  ['returning',repos.name,'ghost'],{remove:['alpha','alpha']},{remove:[repos.name,'omega','ghost']},
  {add:[repos.name,issue.name]},{add:['alpha',issue.name,issue.name,'returning']},
  {add:['ghost',issue.name],remove:[issue.name,'omega']},
  {add:[repos.name,'returning','alpha'],remove:['alpha',repos.name,'returning']},
  {add:['ghost'],remove:['ghost','returning',issue.name,issue.name]},
];
// Preserve the distinction between an empty explicit list and the default.
function selection(filter) {
  return Array.isArray(filter) ? {explicit:true,names:filter.slice()}
    : {add:filter?.add?.slice()??[],remove:filter?.remove?.slice()??[]};
}
const steps=[
  {registry:0,load:[]},
  {registry:0,load:[repos.name,repos.name,'ghost']},
  {registry:1,load:[issue.name,'alpha','returning']},
  {registry:2,load:[]},
  {registry:3,load:['omega','omega']},
  {registry:4,load:[issue.name,repos.name,'alpha']},
];
const traces=[];
let updates=0;
for (const filter of filters) {
  const state=doc.initial();
  if (filter!==undefined) state.modelTools=structuredClone(filter);
  const tx={async doc(token,id) {
    assert.equal(token,AgentDoc);
    assert.equal(id,7);
    return state;
  }};
  const expected=[];
  for (const step of steps) {
    if (step.load.length) {
      await addTools(tx,7,step.load);
      updates++;
    }
    const plugin={name:'synthetic',tools:registries[step.registry]};
    const snapshot={installed:()=>[plugin],extension:name=>name===plugin.name?plugin:undefined};
    const agent=resolveAgent(state,snapshot,{},error=>{throw error});
    expected.push({selection:selection(state.modelTools),
      offered:agent.tools.map(t=>t.name),remaining:agent.deferred.map(t=>t.name)});
  }
  traces.push({initial:selection(filter),expected});
}
const offers='{"revision":'+JSON.stringify(revision)+',\n "registries":[\n'+lines(registries)+
  '\n ],\n "steps":[\n'+lines(steps)+'\n ],\n "traces":[\n'+
  traces.map(({initial,expected})=>'  {"initial":'+JSON.stringify(initial)+',\n  "expected":[\n'+
    lines(expected)+'\n  ]}').join(',\n')+'\n ]\n}\n';
const offerTarget=new URL('../hashish/internal/toolsearch/testdata/pi-tool-offers.json',import.meta.url);
if (mode==='--write') writeFileSync(offerTarget,offers);
else assert.equal(readFileSync(offerTarget,'utf8'),offers,'Durable modelTools behavior changed');
console.log('Durable modelTools',traces.length,'filters,',updates,'loads,',steps.length*traces.length,'offers',mode);
