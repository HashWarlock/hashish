import assert from 'node:assert/strict';

// Two different OAuth principals, plus a second process launched by the
// first principal. No test-only authority or fake preference store.
export async function exercisePreferences(mapper, peer, second, room, product) {
  const search = 'pi.search', context = 'pi.context', documents = 'pi.markdown-documents';
  const read = client => client.post('plugins.read');
  const view = async client => (await client.post('map.view')).products[0].plugins;
  const states = result => Object.fromEntries(result.states.map(s => [s.name, s.on]));
  const change = { revision: 0, plugins: [search], on: false };
  const all = [search, context, documents];
  const initial = await read(mapper);
  assert.equal(initial.revision, 0);
  assert.equal(initial.product, product.id);
  assert.deepEqual(product.plugins, initial);
  assert.deepEqual(initial.states.map(s => s.name), all);
  assert.ok(initial.states.every(s => s.on && s.available && s.source === 'default'));
  const proposal = await mapper.post('plugins.preview', change);
  assert.equal(proposal.status, 'needsCompanions');
  assert.deepEqual(proposal.also, [context]);
  assert.equal(proposal.applied, false);
  assert.deepEqual(await mapper.post('plugins.save', change), proposal);
  assert.deepEqual(await read(mapper), initial);
  const group = {...change, plugins: all};
  const saved = await mapper.post('plugins.save', group);
  assert.equal(saved.applied, true);
  assert.equal(saved.revision, 1);
  assert.equal(saved.status, 'saved');
  assert.ok(saved.states.every(s => !s.on && s.source === 'app'));
  const reopened = await second();
  const persisted = await view(reopened);
  assert.deepEqual(persisted.states, saved.states);
  assert.equal(persisted.revision, 1);
  assert.deepEqual(await read(peer), initial);
  assert.equal((await reopened.post('plugins.save', group, 403)).error, 'Plugin revision conflict');
  const query = {query: 'handoff'};
  await reopened.post('vroom.read', query, 403);
  await mapper.post('vroom.read', {id:room.id, ...query}, 403);
  await reopened.post('vroom.context', room, 403);
  assert.equal((await mapper.post('vroom.read', {id:room.id})).revision, room.revision);
  await peer.post('vroom.read', query);
  await peer.post('vroom.context', room);
  const enable = {revision: 1, plugins:[context], on:true};
  assert.deepEqual((await mapper.post('plugins.preview',enable)).also,[search]);
  const confirmed = {...enable,plugins:[context,search]};
  assert.equal((await mapper.post('plugins.preview',confirmed)).status,'consistent');
  const restored = await reopened.post('plugins.save',confirmed);
  assert.deepEqual(states(restored),{[search]:true,[context]:true,[documents]:false});
  await mapper.post('vroom.read', query);
  await mapper.post('vroom.context', room);
  assert.equal((await read(mapper)).revision, 2);
}
