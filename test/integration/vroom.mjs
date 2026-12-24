import { exercisePreferences } from './plugin-preferences.mjs';
import { exerciseVroomSummary } from './vroom-summary.mjs';
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

// A real two-principal session plus independent CLI processes. Keep this
// fixture offline and on a disposable product. Never require provider keys.
export async function exerciseVroom(root, command, first, peer, mapper, curator, product, second) {
  const room = await command(first, 'vroom', 'create', 'Dispatch operations');
  const { id } = room;
  assert.equal(room.revision, 1);
  assert.equal((await command(peer, 'vroom', 'list')).vrooms[0].id, id);
  const write = (action, revision, fields = {}) => ({ id, requestId: randomUUID(), revision, action, ...fields });
  const message = write('message', 1, { message: 'How do we handle a missed handoff?' });
  const ack = await mapper.post('vroom.write', message);
  assert.equal(ack.revision, 2);
  assert.deepEqual(await mapper.post('vroom.write', message), ack);
  await mapper.post('vroom.write', { ...message, message: 'Different request' }, 403);
  await curator.post('vroom.write', message, 403);
  await mapper.post('vroom.write', write('message', 2, { message: 'Bypass', actor: 'guard' }), 403);
  const target = product.nodes.find(n => n.id === 'product:dispatch');
  const pin = { target: target.id, hash: target.hash };
  await mapper.post('vroom.write', write('pin', 2, { ...pin, hash: 'sha256:' + '1'.repeat(64) }), 403);
  const file = join(root, 'write.json');
  writeFileSync(file, JSON.stringify(write('pin', 2, pin)));
  assert.equal((await command(peer, 'vroom', 'write', file)).revision, 3);
  const address = 'vroom://dispatch/' + id;
  const recipe = { id, revision:3, objective:'Who owns the next delivery review?', stage:'verify',
    template:'review', references:[address + '/entry/2',address + '/summary/1'] };
  const handoff = await mapper.post('vroom.handoff', recipe);
  const recipePath = join(root, 'handoff.json');
  writeFileSync(recipePath, JSON.stringify({...recipe, references:[...recipe.references].reverse()}));
  const repeated = await command(first, 'vroom', 'handoff', recipePath);
  assert.deepEqual(repeated, handoff);
  assert.equal(handoff.digest, 'sha256:' + createHash('sha256').update(handoff.prompt).digest('hex'));
  assert.equal(handoff.bytes, Buffer.byteLength(handoff.prompt));
  assert.deepEqual(JSON.parse(handoff.prompt),handoff.graph);
  assert.deepEqual(handoff.graph.nodes.map(x=>x.id), ['input','context','security','agent','output','exit']);
  assert.deepEqual(handoff.references.map(x=>x.text), [message.message,'Dispatch operations']);
  assert.ok(handoff.guidance.advisory && handoff.guidance.considerations.length);
  for (const change of [{revision:2}, {references:[address + '/entry/3']}, {references:[address]},
    {objective:'password=example-credential'}, {stage:'bypass'}, {template:'unknown'}]) {
    await mapper.post('vroom.handoff',{...recipe,...change},403);
  }
  const watch = await command(first, 'vroom', 'watch', id, '1');
  assert.deepEqual(watch.entries.map(e => e.action), ['message', 'pin']);
  assert.equal((await command(peer, 'vroom', 'show', id)).pins[0].hash, target.hash);
  const packet = await command(first, 'vroom', 'context', id, '3');
  assert.equal(packet.entries[0].message, message.message);
  assert.equal(packet.entries[0].trust, 'untrusted');
  assert.ok(packet.evidence.some(e => e.hash === target.hash));
  assert.ok(packet.rules.length > 0 && packet.bytes <= 32768);
  assert.deepEqual(await mapper.post('vroom.context', { id, revision: 3 }), packet);
  await curator.post('vroom.context', { id, revision: 2 }, 403);
  const task = await mapper.post('vroom.write', write('submit', 3, pin));
  await curator.post('vroom.run', { id, taskId: task.taskId }, 403);
  // A separate process picks up the committed submission.
  const completed = await command(first, 'vroom', 'run', id, task.taskId);
  assert.equal(completed.tasks[0].status, 'completed');
  assert.ok(completed.tasks[0].result.evidenceCount > 0);
  assert.equal(completed.tasks[0].lease, undefined);
  assert.deepEqual(await mapper.post('vroom.run', { id, taskId: task.taskId }), completed);
  const sibling = { ...write('fork', 0), id: randomUUID(), title: 'Alternative',
    sourceId: id, sourceRevision: 3 };
  await curator.post('vroom.write', sibling);
  const copy = await mapper.post('vroom.read', { id: sibling.id });
  assert.equal(copy.tasks.length, 0);
  assert.ok(copy.entries.some(e => e.inherited && e.message === message.message));
  const browse = {id:sibling.id,entries:{limit:1,atRevision:1}};
  const expected = {id:sibling.id,product:'dispatch',revision:1,total:1,more:false,
    items:[{id:1,sourceId:id,revision:2,role:'user',message:message.message}]};
  assert.deepEqual(await mapper.post('vroom.read',browse),expected);
  assert.deepEqual(await curator.post('vroom.read',browse),expected);
  const entriesPath = join(root,'entries.json');
  writeFileSync(entriesPath,JSON.stringify(browse));
  assert.deepEqual(await command(first,'vroom','entries',entriesPath),expected);
  writeFileSync(entriesPath,JSON.stringify({id}));
  await assert.rejects(command(first,'vroom','entries',entriesPath));
  for (const entries of [{},{limit:0},{limit:101},{limit:1,atRevision:2},{limit:1,order:'sideways'}]) {
    await mapper.post('vroom.read',{id:sibling.id,entries},403);
  }
  const query = 'missed handoff';
  const matches = await command(first, 'vroom', 'search', query);
  assert.equal(matches.product, 'dispatch');
  assert.equal(matches.more, false);
  assert.deepEqual(matches.hits.map(h => [h.id,h.revision,h.role,h.snippet]), [[id,2,'user',message.message]]);
  assert.deepEqual(await curator.post('vroom.read',{query}), matches);
  const prior = await command(first, 'vroom', 'history', id, 'miss*', '3');
  assert.equal(prior.indexedThrough, completed.revision);
  assert.deepEqual(prior.hits, matches.hits);
  assert.deepEqual((await mapper.post('vroom.read',{id,query,before:2})).hits, []);
  assert.deepEqual((await mapper.post('vroom.read',{id:sibling.id,query})).hits, []);
  for (const args of [{query,since:0}, {query,before:1}, {query,id,limit:21}, {query,id,before:0},
    {query:'a'.repeat(201)}, {query:'a'.repeat(501),id}, {query,principal:'other'}]) {
    await mapper.post('vroom.read',args,403);
  }
  const reset = await mapper.post('vroom.write', write('reset', completed.revision));
  assert.deepEqual((await mapper.post('vroom.context', { id, revision: reset.revision })).entries, []);
  // Reset changes active context. The source is still readable as history.
  assert.deepEqual(await mapper.post('vroom.read',{query}),matches);
  const privateQuery = 'synthetic-unmatched-phrase-548';
  assert.deepEqual((await mapper.post('vroom.read',{query:privateQuery})).hits, []);
  const stats = await command(first, 'vroom', 'stats');
  assert.equal(stats.phases.find(row=>row.task==='vroom.context' &&
    row.phase==='check' && row.outcome==='done')?.count, 1);
  assert.equal(stats.storage.objects, 2);
  assert.ok(stats.storage.commits >= 8);
  assert.ok(stats.operations.some(m => m.action === 'vroom.message' && m.success === 2));
  assert.ok(!stats.operations.some(m => m.action === 'vroom.pin' && m.success > 0));
  assert.ok(!JSON.stringify(stats).includes(id));
  assert.ok(!readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1').includes(message.message));
  assert.ok(stats.operations.some(m => m.action === 'vroom.handoff' && m.success >= 2));
  for (const action of ['vroom.search','vroom.history','vroom.entries']) {
    assert.ok(stats.operations.some(m => m.action === action && m.success >= 2));
  }
  assert.ok(!readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1').includes(privateQuery));
  const corpus = createHash('sha256').update('dispatch').digest('hex');
  assert.ok(!readFileSync(join(root,'.hashstack','roomsearch-' + corpus + '.sqlite'),'latin1').includes(privateQuery));
  assert.ok(!readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1').includes(recipe.objective));
  const stages = ['plan','design','build','verify','release','operate','respond','retire'];
  const empty = await command(first,'vroom','files',id);
  assert.deepEqual(empty.directories,stages);
  assert.deepEqual(empty.files,[]);
  const path = 'plan/outcome.md';
  const content = 'Review courier exceptions within one business day.';
  const put = write('put_file',reset.revision,{path,content});
  const saved = await mapper.post('vroom.write',put);
  assert.deepEqual(await mapper.post('vroom.write',put),saved);
  const revision = saved.revision;
  const tree = await curator.post('vroom.read',{id,files:true});
  assert.deepEqual(tree.files,[{path,revision,bytes:Buffer.byteLength(content),
    digest:'sha256:' + createHash('sha256').update(content).digest('hex')}]);
  const read = await command(peer,'vroom','file',id,path,String(revision));
  assert.equal(read.content,content);
  assert.ok(!JSON.stringify(await mapper.post('vroom.read',{id})).includes(content));
  for (const args of [{id,files:false},{id,path,files:true},{id,files:true,since:0},
    {id,path,query},{id,revision},{id,files:true,revision:0},{id,path:'plan/../config.json'}]) {
    await mapper.post('vroom.read',args,403);
  }
  const checked = await command(first,'vroom','checkout',id,String(revision));
  assert.equal(checked.files,1);
  assert.equal(readFileSync(join(root,checked.directory,path),'utf8'),content);
  assert.deepEqual(JSON.parse(readFileSync(join(root,checked.directory,'vroom.json'))),tree);
  const moved = await mapper.post('vroom.write',write('move_file',revision,{path,destination:'verify/review.md'}));
  await mapper.post('vroom.read',{id,path},403);
  assert.deepEqual(await mapper.post('vroom.read',{id,path,revision}),read);
  const ref = address + '/file/' + revision + '/' + path;
  const filePacket = await mapper.post('vroom.handoff',{...recipe,revision:moved.revision,stage:'retire',references:[ref]});
  assert.deepEqual(filePacket.references.map(r=>[r.uri,r.text,r.trust]),[[ref,content,'untrusted']]);
  assert.ok(filePacket.guidance.considerations.some(item=>item.id==='nist.mp-6'));
  assert.ok(!readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1').includes(content));
  // Lost receipts, stale hashes and rollback are checked over the same
  // authenticated routes used by the file editor. Only saved excerpts
  // chosen by the reviewer should enter the searchable conversation.
  const docPath = 'verify/review.md';
  const edits = [{old:'one business day',new:'24 hours'},{old:'24 hours',new:'12 hours'}];
  const edit = write('edit_file',moved.revision,{path:docPath,hash:read.digest,edits});
  await exercisePreferences(mapper, curator, second, {id,revision:moved.revision}, product);
  // Inspect the bounded activity window before later room operations can
  // displace the plugin events. The caller verified product.user at sign-in.
  const mapperEvents = (await command(first, 'activity', '--limit', '500')).events;
  for (const action of ['map.plugins.preview','map.plugins.save','map.plugins.read']) {
    assert.ok(mapperEvents.some(e => e.action === action && e.outcome === 'success' &&
      e.user === product.user), 'Missing signed-in activity for ' + action);
  }
  await mapper.post('vroom.write', edit, 403);
  const disabledReview = write('comment_file', moved.revision, {path:docPath, hash:read.digest,
    comments:[{start:0,end:6,text:'Check the objective'}]});
  await mapper.post('vroom.write', disabledReview, 403);
  assert.equal((await mapper.post('vroom.read',{id,path:docPath})).content, content);
  const enabled = await mapper.post('plugins.save',{revision:2,plugins:['pi.markdown-documents'],on:true});
  assert.equal(enabled.revision,3);
  assert.ok(enabled.states.every(s=>s.on && s.source==='app'));
  await mapper.post('vroom.write',{...edit,edits:[edits[0],{old:'missing',new:''}]},403);
  await mapper.post('vroom.write',{...edit,edits:[{...edits[0],content:'unexpected'}]},403);
  await mapper.post('vroom.write',{...edit,hash:'sha256:'+'0'.repeat(64)},403);
  assert.equal((await curator.post('vroom.read',{id,path:docPath})).content,content);
  writeFileSync(file, JSON.stringify(edit));
  const update = await command(first,'vroom','write',file);
  assert.equal(update.revision,moved.revision+1);
  assert.deepEqual(await mapper.post('vroom.write',edit),update);
  const updated = await curator.post('vroom.read',{id,path:docPath});
  assert.equal(updated.content,'Review courier exceptions within 12 hours.');
  const note = 'Check the response objective before release';
  const quote = '12 hours';
  const start = updated.content.indexOf(quote);
  const comments = [{start,end:start+quote.length,text:note}];
  const review = write('comment_file',update.revision,{path:docPath,hash:updated.digest,comments});
  await mapper.post('vroom.write',{...review,comments:[{...comments[0],quote:'forged'}]},403);
  await mapper.post('vroom.write',{...review,comments:[{...comments[0],text:'password=example-credential'}]},403);
  await mapper.post('vroom.write',{...review,hash:read.digest},403);
  const posted = await mapper.post('vroom.write',review);
  assert.equal(posted.revision,update.revision+1);
  assert.deepEqual(await mapper.post('vroom.write',review),posted);
  await curator.post('vroom.write',review,403);
  const feed = await command(peer,'vroom','watch',id,String(moved.revision));
  assert.deepEqual(feed.entries.map(e=>e.action),['edit_file','message']);
  assert.ok(!JSON.stringify(feed).includes('courier exceptions'));
  assert.ok(!JSON.stringify(feed).includes('24 hours'));
  const sent = feed.entries.at(-1);
  assert.deepEqual(sent.document,{path:docPath,revision:update.revision,hash:updated.digest,
    comments:[{...comments[0],quote}]});
  assert.ok(sent.message.includes('<quote>12 hours</quote>'));
  const reviewContext = await mapper.post('vroom.context',{id,revision:posted.revision});
  assert.deepEqual(reviewContext.entries.map(e=>[e.role,e.trust,e.message]),[['user','untrusted',sent.message]]);
  const reviewed = await mapper.post('vroom.handoff',{...recipe,revision:posted.revision,
    references:[address + '/entry/' + posted.revision]});
  assert.deepEqual(reviewed.references.map(r=>[r.text,r.trust]),[[sent.message,'untrusted']]);
  const commentHits = await curator.post('vroom.read',{id,query:'response objective'});
  assert.deepEqual(commentHits.hits.map(h=>h.revision),[posted.revision]);
  const reviewStats = await command(first,'vroom','stats');
  for (const action of ['vroom.edit_file','vroom.comment_file']) {
    assert.ok(reviewStats.operations.some(m=>m.action===action && m.success>=1));
  }
  assert.ok(!readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1').includes(note));
  await exerciseVroomSummary({ root, command, first, peer, mapper, curator, pin });
  return sibling.id;
}
