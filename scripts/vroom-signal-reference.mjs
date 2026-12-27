// Evaluate only the requested modules from the immutable source trees.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

export async function signalReference(repo,prepare=()=>{},load=()=>{}) {
  const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
  assert.match(revision,/^[0-9a-f]{40}$/);
  const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
    encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
  });
  const root=revision+':packages/';
  for (const name of ['durable','chord'])
    assert.equal(git('rev-parse','--verify',root+name).trim(),projects['packages/'+name].tree);
  const schemaTree=git('rev-parse','--verify',root+'schema/src').trim();
  const sources=new Map();
  for (const file of ['durable/src/signals','chord/src/json',
    ...['index','builders','validator','checks','resolver','shared','annotations','coerce','compiler','explain']
      .map(name=>'schema/src/'+name)]) {
    sources.set('pin:/'+file+'.ts',git('cat-file','blob',root+file+'.ts'));
  }
  const aliases=new Map([
    ['@earendil-works/pi-schema','pin:/schema/src/index.ts'],
    ['@earendil-works/chord/json','pin:/chord/src/json.ts'],
  ]);
  prepare(sources,file=>git("cat-file","blob",root+file+".ts"));
  const hooks=registerHooks({
    resolve(specifier,{parentURL}) {
      const url=aliases.get(specifier)??new URL(specifier,parentURL).href;
      assert.ok(sources.has(url),'Unexpected signal dependency '+url);
      return {url,shortCircuit:true};
    },
    load(url) {
      return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
    },
  });
  try {
    const pi=await import('pin:/durable/src/signals.ts');
    const schema=await import('pin:/schema/src/index.ts');
    const extra=await load();
    return {revision,schemaTree,pi,schema,extra};
  }finally{hooks.deregister()}
}
