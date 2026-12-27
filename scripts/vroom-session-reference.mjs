// Shared in-process interpreter for the pinned source. No npm or model access.
import assert from 'node:assert/strict';
import {registerHooks,stripTypeScriptTypes} from 'node:module';

// Resolve only pinned TypeScript modules, as in the idle reset comparison.
const aliases=new Map([
  ['@earendil-works/chord/context','chord/src/context/index.ts'],
  ['@earendil-works/chord/delta','chord/src/delta/index.ts'],
  ['@earendil-works/chord/json','chord/src/json.ts'],
  ['@earendil-works/chord/watch','chord/src/watch.ts'],
  ['@earendil-works/pi-schema','schema/src/index.ts'],
  ['@earendil-works/pi-telemetry','telemetry/src/index.ts'],
]);
export async function sessionReference(git,revision,creationSource) {
  const hooks=registerHooks({
    resolve(specifier,{parentURL}) {
      const url=aliases.has(specifier) ? 'settings:/'+aliases.get(specifier) : new URL(specifier,parentURL).href;
      assert.match(url,/^settings:\/(?:durable|chord|telemetry|schema)\/src\/[\w/-]+\.ts$/);
      return {url,shortCircuit:true};
    },
    load(url) {
      const source=creationSource && url==='settings:/durable/src/harness/fixture-creation.ts' ?
        creationSource : git('cat-file','blob',revision+':packages/'+url.slice('settings:/'.length));
      return {format:'module',source:stripTypeScriptTypes(source),shortCircuit:true};
    },
  });
  try {
    const {SessionImpl}=await import('settings:/durable/src/session/session.ts');
    const {MemoryStorage}=await import('settings:/durable/src/storage/memory.ts');
    const range=await import('settings:/durable/src/harness/context.ts');
    const agent=await import('settings:/durable/src/harness/agent.ts');
    const {UserEntry,ResetEntry}=await import('settings:/durable/src/entries.ts');
    const {BACKGROUND_CONTEXT}=await import('settings:/chord/src/context/index.ts');
    const creation=creationSource ? await import('settings:/durable/src/harness/fixture-creation.ts') : undefined;
    return {SessionImpl,MemoryStorage,range,agent,UserEntry,ResetEntry,context:BACKGROUND_CONTEXT,creation};
  } finally {
    hooks.deregister();
  }
}
