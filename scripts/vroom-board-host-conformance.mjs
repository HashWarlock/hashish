// Run original Pi kind tests, then obtain deterministic observations from
// a fresh instance of that same Chord / Things / canvas server.
import assert from 'node:assert/strict';
import {save} from './lib-pinned-roam.mjs';
import {kindReference} from './lib-pinned-kind.mjs';

const ref=await kindReference();
try{
  const cases=[];
  for(const [file,count] of [['server',24],['here',9],['messages',1]]){
    const passed=await ref.run(file);
    assert.equal(passed.length,count);
    for(const row of passed)cases.push({file,...row});
  }
  assert.equal(cases.length,34);
  const {messages}=await ref.get('plugins/canvas/messages.ts');
  const labels={},samples=[];
  const original=messages.translations[0].messages;
  const second=Object.fromEntries(Object.keys(original).map(k=>[k,'xx '+k]));
  const foreign=ref.base.plugin(messages.namespace).messages({de:second,en:original});
  const names=new Set(['you','follow','stopFollowing','following']);
  for(const [key,value] of Object.entries(original)){
    const type=typeof value!=='function'?'label':names.has(key)?'name':'count';
    const one=messages(key,1);
    const arg=type==='name'?'NameToken':987654;
    const token=type==='name'?arg:ref.base.formatNumber(arg);
    const format=messages(key,arg).replace(token,'{value}');
    if(type!=='label')assert.ok(format.includes('{value}'),key);
    labels[key]={type,format,...(type==='count' && one!==format.replace('{value}','1')?{one}:{})};
    samples.push({key,one,more:messages(key,type==='name'?'Anna':12345),translated:foreign(key,1)});
  }
  save('internal/roomboard/catalog.json',{labels});
  const {BoardKind,BoardViewer,BoardTextView}=await ref.get('plugins/canvas/contract.ts');
  const {default:server}=await ref.get('plugins/canvas/server.ts');
  const {BACKGROUND_CONTEXT:context,until}=ref.base;
  const {kindServer,ids,refused}=ref.testing;
  // Invoke Pi's actual send path up to the SessionControl boundary.
  // Fixed identifiers let the V replay compare the full envelope, including
  // omitted notes, against the exact bytes handed to the session.
  const {sent}=await ref.get('plugins/canvas/sends.ts');
  const {constant}=ref.base;
  const sends=[];
  const testBoard='00000000-0000-4000-8000-000000000001';
  const workspace='00000000-0000-4000-8000-000000000002';
  const actor={kind:'person',person:'sha256:'+'a'.repeat(64),name:'Ann'};
  const target={workspace,board:testBoard,place:constant('pi.sessions.session'),
    given:constant({[testBoard]:{depth:0,name:'Flow "v2"'}}),
    host:{root:async (run,ctx)=>run({...ctx,get:async (control,id)=>{
      assert.equal(id.session,workspace);
      return {send:async input=>{sends.push(input)}};
    }})}};
  const actorCtx={...context,principal:actor,get:async (access,id)=>{
    assert.equal(id.callerKey,'person:'+actor.person);
    return {answer:constant({ticks:['send']}),release(){}};
  }};
  const region={x:1,y:2,w:30,h:40};
  await sent(target,{region,note:'Tidy <this> & that',requestId:'s1'},actorCtx);
  await sent(target,{region,requestId:'s2'},actorCtx);
  assert.equal(sends.length,2);
  const n=await kindServer({name:'pi.canvas',root:'/fixture/canvas',server},BoardKind,context);
  const grants=[],pages=[],views=[],words=[],changes=[];
  const kind=BoardKind.name;
  try {
    const ann=await n.person('Ann'),ben=await n.person('Ben'),board=await n.thingIn(n.pi);
    const session=ids.session('example'),room=await n.workspace(session);
    const agent={kind:'worker',session},own=await n.thingIn(room);
    for(const [caller,actor,at,id] of [['person',ann,n.pi,board],['agent',agent,room,own]]){
      const party=caller==='agent'?{kind:'agent',session}:{kind:'person',person:ann.person};
      for(const role of ['none','viewer','participant','editor','admin']){
        await n.role(at,id,party,role);
        if(role==='none'){
          await refused(n.granted(actor,at,id));
          grants.push({caller,role,members:[]});
        }else grants.push({caller,role,members:await n.granted(actor,at,id)});
      }
    }
    const rect=(id,x)=>({id,x,y:0,w:10,h:10,rotation:0,style:{color:'blue',stroke:'thin',fill:'none'},body:{kind:'rect'}});
    const items=[rect('a',0),rect('b',100),rect('c',200),rect('d',300)];
    const summary=rows=>rows.map(x=>[x.id,x.x,x.y,x.z,x.author.person===ann.person?'Ann':'Ben']);
    const holders=await n.holders([ann,ben],n.pi,board);
    try{
      const [{ref:mine,ctx},{ref:theirs,ctx:other}]=holders.held;
      await mine.add({items},ctx);
      await until(theirs.items,({rows})=>rows.length===4,other);
      for(const args of [{},{first:2},{after:1},{region:{x:90,y:-5,w:130,h:20}}]){
        const page=await theirs.readItems(args,other);
        pages.push({args,rows:summary(page.items),more:page.more});
      }
      const before=n.count('chord.query.runs');
      await theirs.change({changes:[{item:'b',x:9,y:9}]},other);
      for(const {ref,ctx} of holders.held){
        const {rows}=await until(ref.items,({rows})=>rows[1].x===9,ctx);
        changes.push(summary(rows));
      }
      const queries=n.count('chord.query.runs')-before;
      assert.equal(queries,0);
      const text={...rect('t',5),body:{kind:'text',text:'Kickoff',size:24}};
      await mine.add({items:[text]},ctx);
      const editor=await ctx.get(BoardTextView,{workspace:n.pi,board,item:'t'});
      const start=await editor.textOpen({},ctx);
      words.push(start.snapshot.text);
      await editor.textEdit({lineage:start.snapshot.lineage,client:start.client,seq:1,
        mutations:[[2,null,0,start.client.toString(36)+'.0',0,'New ']]},ctx);
      words.push((await editor.textOpen({},ctx)).snapshot.text);
      await theirs.change({changes:[{item:'t',text:'Launch'}]},other);
      words.push((await editor.textOpen({},ctx)).snapshot.text);
      editor.release();
      const names=new Map([[ann.person,'Ann'],[ben.person,'Ben']]);
      const viewport={x:0,y:0,w:800,h:600};
      const see=async(count,check=()=>true)=>{
        const rows=await until(mine.here,list=>list.length===count&&check(list),ctx);
        views.push(rows.map(r=>[r.tab,names.get(r.by.person),r.name,r.viewport,r.cursor]));
      };
      const first=await ctx.get(BoardViewer,{workspace:n.pi,board,tab:'same'});
      const next=await other.get(BoardViewer,{workspace:n.pi,board,tab:'same'});
      await see(0);
      await first.look({viewport,cursor:{x:1,y:2}},ctx);
      await see(1);
      await next.look({viewport,cursor:null},other);
      await see(2);
      await first.look({viewport,cursor:{x:9,y:7}},ctx);
      await see(2,rows=>rows[0].cursor?.x===9);
      await first.leave(ctx);
      await see(1);
      await next.leave(other);
      await see(0);
      const again=await ctx.get(BoardViewer,{workspace:n.pi,board,tab:'again'});
      await again.look({viewport,cursor:null},ctx);
      await see(1);
      again.release();next.release();first.release();
      save('internal/roomboard/testdata/pi-board-host.json',{cases,kind,grants,pages,changes,queries,words,views,samples,sends});
      console.log('Pi kind host',cases.length,'callbacks,',grants.length,'role projections,',pages.length,'pages,',
        queries,'follow queries,',words.length,'text snapshots,',views.length,'viewer lists,',samples.length,'message keys,',sends.length,'session inputs');
    }finally{await holders.release()}
  }finally{
    await n.close();
    assert.deepEqual(n.world.errors,[]);
  }
}finally{ref.close()}
