import assert from 'node:assert/strict';
import {mkdirSync,readFileSync} from 'node:fs';
import {join} from 'node:path';
import {exerciseLanguages} from './application-translations.mjs';
import {isolatedKeyring} from './keyring.mjs';

// Sign in separately through the issuer, using a new home, credential
// store, process and map secret. Only the approved product root is shared.
export async function exercisePersonalPreferences(t,{root,home,first,user,mapper,curator,start,command}) {
  const otherHome=join(home,'second-signin');
  mkdirSync(otherHome,{mode:0o700});
  const other={...first,...await isolatedKeyring(t,otherHome),HASHSTACK_AGENT:'room_reader'};
  assert.equal((await command(other,'login')).user,user);
  const key='pi.transcript.detail';
  const read=client=>client.post('preferences.read',{key});
  const choice=(value,revision)=>({key,version:1,value,revision});
  const defaults=choice(2,0);
  const initial=await mapper.post('map.view');
  assert.deepEqual(initial.personalDetail,defaults);
  const second=await start(other);
  try {
    assert.deepEqual(await read(second),defaults);
    await second.post('preferences.save',{...choice(4,0),user},403);
    await second.post('preferences.save',choice('4',0),403);
    await second.post('preferences.save',{...choice(1,0),version:2},403);
    await second.post('preferences.save',choice(5,0),403);
    assert.deepEqual(await read(mapper),defaults);
    assert.deepEqual(await second.post('preferences.save',choice(4,0)),choice(4,1));
    assert.equal((await mapper.post('preferences.save',choice(3,0),403)).error,'Personal preference changed');
    assert.deepEqual(await read(mapper),choice(4,1));
    const view=await mapper.post('map.view');
    assert.deepEqual(view.personalDetail,choice(4,1));
    assert.equal(view.index.root,initial.index.root);
    assert.deepEqual(view.products,initial.products);
    assert.deepEqual(await read(curator),defaults);
    assert.deepEqual((await curator.post('map.view')).personalDetail,defaults);
    assert.deepEqual(await mapper.post('preferences.read',{key:'absent.setting'}),
      {key:'absent.setting',version:0,value:null,revision:0});
  } finally { await second.close(); }
  const restarted=await start(other);
  try {
    assert.deepEqual(await read(restarted),choice(4,1));
    assert.deepEqual(await mapper.post('preferences.save',choice(2,1)),choice(2,2));
    assert.deepEqual(await read(restarted),choice(2,2));
    if (process.env.HASHISH_VROOM_BROWSER==='1') await exerciseLanguages(mapper,restarted,curator);
    assert.deepEqual(await read(curator),defaults);
  } finally { await restarted.close(); }
  const file=readFileSync(join(root,'.hashstack','personal-preferences.sqlite'),'latin1');
  assert.ok(!file.includes(user) && !file.includes(key));
  assert.ok(!readFileSync(join(root,'.hashstack','audit.sqlite'),'latin1').includes(key));
}
