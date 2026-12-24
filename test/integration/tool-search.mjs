import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

// Reuse the signed-in map sessions and real V worker. The policy also
// grants the mapper write skills and workers, which must stay out of search.
export async function exerciseToolSearch(root, command, first, mapper, curator, fixture) {
  const start = fixture.calls.length;
  const {id} = await command(first,'vroom','create','Dispatch tool review');
  const write = (args,status=200)=>mapper.post('vroom.write',args,status);
  const setting = (room=id)=>mapper.post('vroom.read',{id:room,toolSetting:true});
  const context = (args,status=200)=>mapper.post('vroom.context',{id,...args},status);
  const edit = (revision,action)=>({id,revision,action,requestId:randomUUID()});
  const search = (revision,query)=>({...edit(revision,'tool_search'),query});
  const marker = 'dispatchsearchmarker';
  const firstSearch = {...search(1,'timings '+marker),limit:1};
  const {tools} = await command(first,'skills');
  const declarations = ['vroom_stats','find'].map(name=>{
    const {description,inputSchema} = tools.find(tool=>tool.name===name);
    return {name,description,inputSchema};
  });
  const hidden = value=>assert.doesNotMatch(JSON.stringify(value),
    /dispatchsearchmarker|"vroom_stats"|"find"|"inputSchema"|"modelTools"|"addTools"/);
  assert.deepEqual((await setting()).tools,[]);
  await curator.post('vroom.read',{id,toolSetting:true},403);
  await curator.post('vroom.write',firstSearch,403);
  for (const invalid of [{query:undefined},{query:'  '},{query:42},{query:'ü'.repeat(251)},
    {limit:0},{limit:1.5},{limit:33},{limit:'1'},{addTools:['find']},{actor:'mapper'}]) {
    await write({...firstSearch,...invalid},403);
  }
  const loaded = await write(firstSearch);
  assert.equal(loaded.revision,2);
  assert.deepEqual(loaded.result,{
    details:{loaded:['vroom_stats']},control:{addTools:['vroom_stats']},
    output:[{type:'text',text:'Loaded 1 tool. They are available from your next call:\n- vroom_stats: '+declarations[0].description}]
  });
  assert.deepEqual(await write(firstSearch),loaded);
  await write({...firstSearch,query:'literal'},403);
  await write(search(1,'literal'),403);
  const second = await write(search(2,'literal'));
  assert.deepEqual(second.result.details.loaded,['find']);
  // Exclude both loaded tools, a write action, an extension, and another
  // agent's compare skill. None may influence the returned matches.
  const empty = await write(search(3,'timings literal disconnect qwen stakeholder'));
  assert.deepEqual(empty.result,{
    details:{loaded:[]},output:[{type:'text',text:'No matching tools found.'}]
  });
  assert.equal(empty.revision,4);
  assert.deepEqual((await setting()).tools,declarations);
  assert.deepEqual(await command(first,'vroom','tools',id),{id,revision:4,tools:declarations});
  await mapper.post('vroom.read',{id,toolSetting:true,since:1},403);
  await curator.post('vroom.context',{id,revision:4,includeTools:true},403);
  await curator.post('vroom.write',edit(4,'clear_tools'),403);
  await write({...edit(4,'clear_tools'),query:'ignored'},403);
  hidden(await mapper.post('vroom.read',{id}));
  hidden(await curator.post('vroom.read',{id,since:1}));
  assert.deepEqual((await mapper.post('vroom.read',{id,query:marker})).hits,[]);
  const plain = await context({revision:4});
  hidden(plain);
  const preview = await context({revision:4,includeTools:true});
  assert.deepEqual(preview.modelTools,declarations);
  assert.notEqual(preview.digest,plain.digest);
  for (const invalid of [{includeTools:false},{includeTools:1},{modelTools:declarations}]) {
    await context({revision:4,...invalid},403);
  }

  // Freeze the approved declarations and a file in one turn. An ordinary
  // generation omits the private selection even while it is still loaded.
  const path = 'plan/tools.txt', content = 'Check delivery controls.';
  await write({...edit(4,'put_file'),path,content});
  const generate = (args,status=200)=>mapper.post('vroom.generate',
    {id,provider:'local_reply',requestId:randomUUID(),...args},status);
  const prompt = {revision:5,prompt:'Who reviews dispatch?'};
  await generate({...prompt,modelTools:declarations},403);
  await generate({...prompt,includeTools:false},403);
  const parent = await generate(prompt);
  const attachment = {path,revision:parent.revision,digest:'sha256:'+createHash('sha256').update(content).digest('hex')};
  const review = {revision:parent.revision,includeTools:true,attachments:[attachment]};
  const combined = await context(review);
  assert.deepEqual(combined.modelTools,declarations);
  assert.equal(combined.attachments[0].content,content);
  const request = {...review,requestId:randomUUID(),afterTaskId:parent.taskId,prompt:'What should I review?'};
  const child = await generate(request);
  const clear = edit(child.revision,'clear_tools');
  const cleared = await write(clear);
  assert.deepEqual(await write(clear),cleared);
  assert.deepEqual(await write(firstSearch),loaded);
  assert.deepEqual(await generate(request),child);
  assert.deepEqual((await setting()).tools,[]);
  hidden(await context({revision:cleared.revision,includeTools:true}));
  assert.equal(fixture.calls.length,start);
  for (const {taskId} of [parent,child]) {
    const room = await mapper.post('vroom.run',{id,taskId});
    assert.equal(room.tasks.find(task=>task.id===taskId).status,'completed');
    hidden(room);
    const {key,body} = fixture.calls.at(-1);
    assert.equal(key,taskId);
    assert.equal(body.tools,undefined);
    assert.ok(!JSON.stringify(body).includes(marker));
    const packet = JSON.parse(body.messages[1].content).untrustedContext;
    if (key===parent.taskId) hidden(packet);
    else {
      assert.deepEqual(packet.modelTools,declarations);
      assert.deepEqual(packet.attachments,combined.attachments);
      assert.ok(packet.revision>cleared.revision);
    }
  }
  assert.equal(fixture.calls.length,start+2);
  fixture.check();
  const branch = randomUUID();
  await write({id:branch,action:'fork',title:'Dispatch tool history',revision:0,
    requestId:randomUUID(),sourceId:id,sourceRevision:2});
  assert.deepEqual((await setting(branch)).tools,declarations.slice(0,1));
  await write({...edit(1,'reset'),id:branch});
  assert.deepEqual((await setting(branch)).tools,declarations.slice(0,1));
  assert.deepEqual((await setting()).tools,[]);
  const {operations} = await mapper.post('vroom.stats');
  for (const action of ['vroom.tool_search','vroom.tool_setting','vroom.clear_tools']) {
    assert.ok(operations.some(row=>row.action===action && row.success>0));
  }
  for (const db of ['audit','vroom']) {
    assert.ok(!readFileSync(join(root,'.hashstack',db+'.sqlite'),'latin1').includes(marker));
  }
  console.log('Signed-in tool search, private branch settings and frozen model context passed');
}
