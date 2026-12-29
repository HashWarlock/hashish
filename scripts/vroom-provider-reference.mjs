// Execute Pi's three built-in provider registrations, the original nine
// callbacks and the real provider member handlers. Only the store, account,
// watchables, approvals and catalog stand-in are supplied here. Never fetch
// a vendor catalog or put a credential into the output.
import assert from 'node:assert/strict';

export async function providerReference(roam,block,load,shared,labels) {
  const file=name=>roam('plugins/providers/'+name);
  const {PluginError,DEFAULT_PROMPT_CACHE,ModelRows}=shared;
  const code=file('model-provider');
  const providersPlugin={id:s=>'pi.providers.'+s,interface:(_,entry)=>entry};
  const messages={message:key=>key};
  const stub=()=>({});
  const contract=load(block(file('contract'),'export const ModelProvider =',"/** A model provider's id"),
    'ModelProvider',{providersPlugin,messages,ModelProviderInfo:{},listOf:stub,ModelInfo:{},
      ModelsRefreshedAt:{},PromptCache:{},method:stub,obj:stub,opt:stub,str:stub,ModelId:{},
      RequestAuth:{},AttemptId:{},nul:stub,PromptCacheChange:{},viewer:'viewer'});
  assert.equal(contract.version,2);
  const {ticks}=contract;
  assert.equal(ticks.read.for,'people');
  assert.equal(ticks.use.for,'agents');
  assert.equal(ticks.manage.for,'people');
  const changed=load(block(file('prompt-cache'),'export function changedPromptCache','/** Applies'),
    'changedPromptCache',{});
  const refusal=load(block(file('provider-request'),'export function refusal('),'refusal',
    {providersPlugin,PluginError});
  const [ModelProviderAccount,ModelProviderStore,ProviderSetup]=['account','store','setup'];
  const codes={NOT_OFFERED:'pi.providers.not-offered'};
  const base=[
    block(code,'export function serveBuiltInKind','const COMPATIBLE:'),
    block(code,'function personOf(','/** Whether'),
    block(code,'function checked(','/**\n * Where'),
    block(code,'function infoOf('),
  ].join('\n');
  const serve=load(base,'serveBuiltInKind',{
    ...codes,PluginError,messages,refusal,DEFAULT_PROMPT_CACHE,
    ModelProviderAccount,ModelProviderStore,ProviderSetup,
    invalid:()=>new PluginError('invalid'),flowOf:k=>k.name,
    thingServer:(host,kind,handlers)=>host.set(kind.name,handlers),
    sameRoute:(left,right)=>left===right,setupRoute:s=>s.route,fileKeyOf:()=>undefined,
  });
  const kinds=['anthropic','openai'].map(providerType=>({
    name:'pi.providers.'+providerType,contract,providerType,
  }));
  const registered=new Map();
  for(const kind of kinds)serve(registered,kind,{providerType:kind.providerType,name:kind.providerType});
  const catalog=[
    {model:'fast',name:'Alpha',thinkingLevels:['off','low','high']},
    {model:'standard',name:'Alpha',thinkingLevels:['high']},
    {model:'vision',name:'Vision',thinkingLevels:[]},
  ].sort(ModelRows.compare);
  let opened=0,closed=0,stands=0,released=0;
  const catalogStandIn=async()=>{stands++;return {origin:'fixture',close(){released++;}};};
  function server(live) {
    opened++;
    const provider='account',workspace='s1';
    let kind,epoch='v1',removed=false,resolved=0,moved='',refreshes=0;
    const row={method:'api_key',status:'signedIn',keyFrom:'secret',signedFor:'approved',
      promptCache:{...DEFAULT_PROMPT_CACHE}};
    const setup={value:{kind:'none',route:'approved'}};
    const store={
      rows:{one:{}},problems:{value:{}},
      async setOverride({provider:id,owner,model,patch}){
        assert.equal(id,provider);assert.ok(owner);assert.equal(model,catalog[0].model);
        assert.equal(patch.maxTokens,1000);setup.value.kind='configured';epoch='v2';
      },
      async replace({attempt}){assert.equal(attempt,'no-such-attempt');throw Error('unfinished');},
      async authorize(){resolved++;return {auth:{headers:{}}};},
      async request({model,modelRevision}){
        assert.equal(model,catalog[0].model);
        if(modelRevision!==epoch)throw refusal('stale',provider,{});
        resolved++;
        if(moved==='changed')epoch='v3';
        if(moved==='removed')removed=true;
        return {auth:{headers:{}}};
      },
      async setPromptCache({change}){return row.promptCache=changed(row.promptCache,change);},
    };
    const account={
      catalog:{value:{kind:'listed'}},rows:catalog,
      refreshedAt:{value:{kind:live?'never':'none'}},
      async refresh(){
        if(!live)throw Error('static');
        refreshes++;this.refreshedAt.value={kind:'refreshed',at:refreshes};
      },
      async bound({model}){return !removed&&model===catalog[0].model?{revision:epoch}:null;},
    };
    const self={
      get:key=>({store,account,setup:{setup}})[key],
      liveQuery:()=>({value:{rows:[row]}}),
      list:(_,rows)=>({value:{watch:async()=>({value:{rows,moreAfter:false},stop:async()=>{}})}}),
      derive:(sources,compute)=>({get value(){return compute(sources.map(s=>s.value));}}),
    };
    function open(principal){
      if(principal.session!==workspace)throw Error('foreign workspace');
      const caller=principal;
      const members=registered.get(kind.name).implement({thing:provider,caller,self});
      const allowed=principal.kind==='worker'?ticks.use:principal.person==='Ann'?ticks.manage:ticks.read;
      const available=new Set([...Object.keys(contract.state),...(allowed.gives??[])]);
      return Object.fromEntries(Object.entries(members).filter(([key])=>available.has(key)));
    }
    const host={
      get:async key=>self.get(key),
      root:async(fn,_,{principal})=>fn({get:async(type,at)=>{
        assert.equal(type,contract);assert.deepEqual(at,{workspace,thing:provider});
        return open(principal);
      }}),
    };
    return {host,open,setup,row,account,store,
      counts:()=>({resolved,refreshes}),move:action=>{moved=action;},
      workspace:async s=>s,person:async(person,session=workspace)=>({kind:'person',person,session}),
      make:async(_,id,value)=>{assert.equal(id,workspace);kind=value;return provider;},
      close(){closed++;},
    };
  }
  let active;
  const tests=[];
  const modelProviderCases=load(block(roam('src/api/v1/testing/model-provider-kit'),'export function modelProviderCases('),
    'modelProviderCases',{...shared,describe:(_,fn)=>fn(),it:(_,fn)=>tests.push(fn),
      within:stub,until:async(signal,match)=>{assert.ok(match(signal.value));return signal.value;}});
  const plans=[];
  load(block(file('test/model-provider-kit.test'),"// Two of pi-ai's providers"),'true',{
    context:{},ModelProviderAccount,ModelProviderStore,own:{providerType:x=>x},
    catalogStandIn,builtInModelProviders:()=>kinds,
    providersServer:async(_a,_b,opts)=>active=server(Boolean(opts?.modelCatalogOrigin)),
    modelProviderCases:(name,setup)=>plans.push({name,setup}),
  });
  assert.equal(plans.length,3);
  const profiles=[];
  for(const plan of plans){
    tests.length=0;
    modelProviderCases(plan.name,plan.setup);
    assert.equal(tests.length,labels.length);
    const passed=[],skipped=[];
    let resolved=0,refreshes=0;
    for(const [i,run] of tests.entries()){
      const after=[];let skip=false;
      try{
        await run({after:fn=>after.push(fn),skip:()=>{skip=true;}});
        (skip?skipped:passed).push(labels[i]);
        const counts=active.counts();resolved+=counts.resolved;refreshes+=counts.refreshes;
      }finally{for(const close of after.reverse())await close();}
    }
    profiles.push({name:plan.name,passed,skipped,resolved,refreshes});
  }
  assert.equal(opened,27);assert.equal(closed,opened);assert.equal(stands,9);assert.equal(released,stands);

  // Move a model after the store has answered but before Pi's final
  // binding read. Exercise both halves of an incomplete request as well.
  const checks=[];
  for(const configured of [false,true]){
    for(const action of ['empty','model','revision','stale','current','changed','removed']){
      const s=server(false);
      await s.make(null,'s1',kinds[0]);
      if(configured)s.setup.value.kind='configured';
      const ref=s.open({kind:'worker',session:'s1'});
      const request={model:catalog[0].model,revision:action==='stale'?'old':'v1'};
      if(['empty','model'].includes(action))delete request.revision;
      if(['empty','revision'].includes(action))delete request.model;
      s.move(action);
      let outcome='ok';
      try{await ref.authorize(request,{});}catch(error){
        assert.ok(error instanceof PluginError);
        outcome=error.code.replace('pi.providers.','');
      }
      checks.push({configured,action,outcome,resolved:s.counts().resolved});
      s.close();
    }
  }
  const patches=[];
  for(const retention of ['short','long'])for(const warm of [false,true]){
    for(const keep of ['', 'short','long'])for(const heat of ['','yes','no']){
      const next=changed({retention,warm},{retention:keep||undefined,warm:heat?heat==='yes':undefined});
      patches.push({retention,warm,keep,heat,next});
    }
  }
  assert.equal(opened,closed);
  return {profiles,checks,patches};
}
