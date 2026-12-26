// Real signed-in launchers in separate processes share a private product pair.
// One editor uses keyboard and pointer controls. The peer uses the local API.
import assert from 'node:assert/strict';

const move = (id, x, revision) => ({action:'move',id,x,y:40,revision});
const edge = (action, revision) => ({action,from:'returns',to:'dispatch',revision});
const edit = (post, args, status = 200) => post('map.layout',undefined,args,status);
const view = async post => (await post('map.view')).layout;
const pair = revision => [{from:'dispatch',to:'returns',revision}];

export async function editSharedMap(page, url, first, peer) {
  const start = await view(first);
  assert.deepEqual(start,await view(peer));
  assert.deepEqual(start,{positions:[],connections:[],editable:true});
  await Promise.all([edit(first,move('dispatch',0,0)),edit(peer,move('returns',450,0))]);
  const both = await view(first);
  assert.equal(both.positions.length,2);
  assert.deepEqual(both,await view(peer));
  await page.goto('about:blank');
  await page.goto(url.href);
  const card = id => page.locator('.product-node[data-product="'+id+'"] .node-main');
  await card('dispatch').waitFor();
  async function attempt(gesture, revision, conflict) {
    const result = page.waitForResponse(r=>r.url()===url.origin+'/api' && r.request().postDataJSON().tool==='map.layout');
    await gesture();
    const response = await result;
    assert.equal(response.request().postDataJSON().args.revision,revision);
    assert.equal(response.status(),conflict ? 409 : 200);
    if (conflict) {
      assert.deepEqual(await response.json(),{error:'This map item changed. Refresh the map before editing it again.'});
      await page.getByText('This '+conflict+' changed in another session.',{exact:false}).waitFor();
    }
    await page.locator('main:not([inert])').waitFor();
  }
  const nudge = () => card('dispatch').press('ArrowRight');
  const connect = async () => {
    await page.getByRole('button',{name:'Connect',exact:true}).click();
    await card('dispatch').click();
    await card('returns').click();
  };
  const remove = async () => {
    await page.locator('.edge-mark').click();
    await page.keyboard.press('Delete');
  };
  const winner = await edit(peer,move('dispatch',60,1));
  await attempt(nudge,1,'card');
  assert.deepEqual(await view(first),winner);
  await attempt(nudge,2);
  assert.deepEqual((await view(peer)).positions[0],{id:'dispatch',x:70,y:40,revision:3});

  // Both an absent pair and a visible one can change and look identical again.
  await edit(peer,edge('connect',0));
  await edit(peer,edge('disconnect',1));
  await attempt(connect,0,'connection');
  assert.deepEqual((await view(first)).removed,pair(2));
  await attempt(connect,2);
  await edit(peer,edge('disconnect',3));
  await edit(peer,edge('connect',4));
  await attempt(remove,3,'connection');
  assert.deepEqual((await view(first)).connections,pair(5));
  await attempt(remove,5);
  const saved = await view(peer);
  assert.deepEqual(saved.removed,pair(6));
  assert.deepEqual(saved.connections,[]);
  return saved;
}

export async function reopenSharedMap(first, peer, saved) {
  assert.deepEqual(await view(first),saved);
  assert.deepEqual(await view(peer),saved);
  await edit(first,move('dispatch',100,2),409);
  await edit(peer,edge('connect',0),409);
  assert.deepEqual(await view(peer),saved);
  await Promise.all([edit(first,move('dispatch',100,3)),edit(peer,edge('connect',6))]);
  const final = await view(first);
  assert.deepEqual(final,await view(peer));
  assert.deepEqual(final.positions[0],{id:'dispatch',x:100,y:40,revision:4});
  assert.deepEqual(final.connections,pair(7));
  assert.ok(!('removed' in final));
}
