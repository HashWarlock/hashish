// Run only selected source modules from the pinned Git object database.
// The facade excludes UI, host and network entry points.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {registerHooks,stripTypeScriptTypes} from 'node:module';

export async function storeReference(repo,{migration=false,documents=false,registries=false,jobs=false,persistence=false,entries=false,telemetry=false,board=false}={}) {
  const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
  assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  const native=new Set(['node:sqlite','node:path','node:fs/promises']);
  const alias=new Map([
    ['@earendil-works/chord','pin:/chord/src/store-exports.ts'],
    ['@earendil-works/chord/delta','pin:/chord/src/delta/index.ts'],
    ['@earendil-works/pi-schema','pin:/schema/src/index.ts'],
    ['@earendil-works/pi-telemetry','pin:/telemetry/src/index.ts'],
  ]);
  const facade=['contracts/index','store/adapter','store/apply-batch','store/engine','store/index']
    .map(n=>"export * from './"+n+".ts';").join('\n');
  const hooks=registerHooks({
    resolve(specifier,{parentURL}) {
      if(native.has(specifier))return {url:specifier,shortCircuit:true};
      const url=alias.get(specifier)??new URL(specifier,parentURL).href;
      assert.match(url,/^pin:\/(chord|durable|schema|telemetry)\/src\/[a-zA-Z0-9/_-]+\.ts$/);
      return {url,shortCircuit:true};
    },
    load(url,context,next) {
      if(native.has(url))return next(url,context);
      if(url===alias.get('@earendil-works/chord'))return {format:'module',source:facade,shortCircuit:true};
      const source=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':packages/'+url.slice(5)],{encoding:'utf8'});
      return {format:'module',source:stripTypeScriptTypes(source),shortCircuit:true};
    },
  });
  try {
    if(board){
      const store=await import('pin:/chord/src/store-exports.ts');
      const {invalid}=await import('pin:/chord/src/data/errors.ts');
      const {BACKGROUND_CONTEXT:context}=await import('pin:/chord/src/context/index.ts');
      const {createHost,defineFacet}=await import('pin:/chord/src/host/index.ts');
      const {NodeSqliteDatabase}=await import('pin:/chord/src/sqlite/node.ts');
      const {nullable,compile}=await import('pin:/schema/src/index.ts');
      return {...store,invalid,nullable,compile,context,createHost,defineFacet,NodeSqliteDatabase};
    }
    if(telemetry){
      const {textCodec}=await import('pin:/chord/src/link/text.ts');
      const {TelemetryRecorder}=await import('pin:/chord/src/telemetry-ingest/recorder.ts');
      const {sendPageTelemetry,sendWorkerTelemetry}=await import('pin:/chord/src/telemetry-ingest/sender.ts');
      const {carrierOf,parentOf}=await import('pin:/chord/src/telemetry.ts');
      const {telemetryIngestFacet}=await import('pin:/chord/src/telemetry-ingest/facet.ts');
      const {BACKGROUND_CONTEXT:context}=await import('pin:/chord/src/context/index.ts');
      const {hostKind}=await import('pin:/chord/src/contracts/index.ts');
      const {createHost}=await import('pin:/chord/src/host/index.ts');
      const {memoryLinkPair}=await import('pin:/chord/src/link/link.ts');
      return {revision,context,hostKind,createHost,memoryLinkPair,textCodec,TelemetryRecorder,
        sendPageTelemetry,sendWorkerTelemetry,carrierOf,parentOf,telemetryIngestFacet};
    }
    if(registries){
      const {BACKGROUND_CONTEXT:context}=await import('pin:/chord/src/context/index.ts');
      const {Batch}=await import('pin:/chord/src/state/batch.ts');
      const {WritableSource}=await import('pin:/chord/src/state/writable.ts');
      const {Derive}=await import('pin:/chord/src/state/derive.ts');
      const {defineRegistry,keyedEntries,orderedEntries}=await import('pin:/chord/src/registries/index.ts');
      const {RegistryRecord}=await import('pin:/chord/src/registries/record.ts');
      const {RegistryContribution}=await import('pin:/chord/src/registries/contribution.ts');
      return {revision,context,Batch,WritableSource,Derive,defineRegistry,keyedEntries,orderedEntries,
        RegistryRecord,RegistryContribution};
    }
    const {StoreStorage}=await import('pin:/durable/src/storage/store/index.ts');
    const {openStore,sqliteBackend,applyBatch,importStore}=await import('pin:/chord/src/store-exports.ts');
    const {openNodeSqliteDatabase}=await import('pin:/chord/src/sqlite/node.ts');
    const {BACKGROUND_CONTEXT:context}=await import('pin:/chord/src/context/index.ts');
    const base={revision,StoreStorage,openStore,sqliteBackend,applyBatch,importStore,openNodeSqliteDatabase,context};
    if(migration)return {...base,apply:(await import('pin:/chord/src/delta/index.ts')).apply};
    if(entries)return {...base,entries:await import('pin:/durable/src/entries.ts')};
    if(!documents&&!jobs&&!persistence)return base;
    const {Batch}=await import('pin:/chord/src/state/batch.ts');
    const {Documents}=await import('pin:/chord/src/documents/documents.ts');
    const {SealToken}=await import('pin:/chord/src/documents/fence.ts');
    const {defineDocument}=await import('pin:/chord/src/documents/definition.ts');
    const {obj,int,str,opt,bool}=await import('pin:/chord/src/contracts/index.ts');
    const docs={...base,Batch,Documents,SealToken,defineDocument,obj,int,str,opt,bool};
    if(persistence){
      const {Persistence,storedAfter}=await import('pin:/chord/src/documents/persistence.ts');
      const {track}=await import('pin:/chord/src/delta/index.ts');
      const {DurableObjectSqliteDatabase}=await import('pin:/chord/src/sqlite/cloudflare.ts');
      return {...docs,Persistence,storedAfter,track,DurableObjectSqliteDatabase};
    }
    if(!jobs)return docs;
    const {defineJob}=await import('pin:/chord/src/jobs/definition.ts');
    const {JobRecords}=await import('pin:/chord/src/jobs/records.ts');
    const {JobRun}=await import('pin:/chord/src/jobs/run.ts');
    const {storedRun}=await import('pin:/chord/src/jobs/stored.ts');
    const {nextDelay}=await import('pin:/chord/src/host/backoff.ts');
    return {...docs,defineJob,JobRecords,JobRun,storedRun,nextDelay};
  }finally{hooks.deregister()}
}
