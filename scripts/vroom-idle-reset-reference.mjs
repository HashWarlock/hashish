// Run the idle Conversation.reset path from the pinned Pi repository.
// No model, tool or task scheduler is needed for an immediate write.
import assert from 'node:assert/strict';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

const aliases = new Map([
  ['@earendil-works/chord/context','chord/src/context/index.ts'],
  ['@earendil-works/chord/delta','chord/src/delta/index.ts'],
  ['@earendil-works/chord/json','chord/src/json.ts'],
  ['@earendil-works/chord/watch','chord/src/watch.ts'],
  ['@earendil-works/pi-schema','schema/src/index.ts'],
  ['@earendil-works/pi-telemetry','telemetry/src/index.ts'],
]);

function excerpt(source,start,end) {
  const from=source.indexOf(start), to=source.indexOf(end,from);
  assert.ok(from>=0 && to>from, 'Missing Pi excerpt '+start);
  return source.slice(from,to);
}

async function loadRuntime(git,revision) {
  function pinned(path) {
    // Keep the original conversation class and document definition. Import
    // only the dependencies needed by the methods under test. A call to
    // startRun would mean admission scheduled generation and fails the test.
    if (path==='durable/src/harness/generation.ts')
      return 'export function startRun() { throw Error("Unexpected run during idle reset"); }';
    const source=git('cat-file','blob',revision+':packages/'+path);
    if (path==='durable/src/harness/harness.ts')
      return 'import {ResetEntry} from "../entries.ts"; import {readContext} from "./context.ts"; export '+
        excerpt(source,'class ConversationImpl<','/**\n * Request identity of a Harness');
    if (path==='durable/src/harness/live.ts')
      return 'import {defineDoc} from "../documents.ts";\n'+
        excerpt(source,'export const LiveDoc =','export const PROGRESS_COMMIT:');
    return source;
  }
  const hooks=registerHooks({
    resolve(specifier,{parentURL}) {
      const url=aliases.has(specifier) ? 'idle:/'+aliases.get(specifier) : new URL(specifier,parentURL).href;
      assert.match(url,/^idle:\/(?:durable|chord|telemetry|schema)\/src\/[\w/-]+\.ts$/);
      return {url,shortCircuit:true};
    },
    load(url) {
      return {format:'module',source:stripTypeScriptTypes(pinned(url.slice('idle:/'.length))),shortCircuit:true};
    },
  });
  try {
    const {SessionImpl}=await import('idle:/durable/src/session/session.ts');
    const {MemoryStorage}=await import('idle:/durable/src/storage/memory.ts');
    const {Submissions}=await import('idle:/durable/src/harness/submissions.ts');
    const {ConversationImpl}=await import('idle:/durable/src/harness/harness.ts');
    const {UserEntry,ResetEntry}=await import('idle:/durable/src/entries.ts');
    const {BACKGROUND_CONTEXT}=await import('idle:/chord/src/context/index.ts');
    return {SessionImpl,MemoryStorage,Submissions,ConversationImpl,UserEntry,ResetEntry,context:BACKGROUND_CONTEXT};
  } finally {
    hooks.deregister();
  }
}

export async function captureIdleResets(git,revision) {
  const {SessionImpl,MemoryStorage,Submissions,ConversationImpl,UserEntry,ResetEntry,context}=
    await loadRuntime(git,revision);
  const reset=message=>message===undefined ? {action:'reset'} : {action:'reset',message};
  const note=message=>({action:'message',message});
  const scenarios=[];
  async function run(name,actions) {
    let tick=7, resumes=0;
    const now=()=>tick;
    const storage=new MemoryStorage();
    const session=new SessionImpl(storage,now);
    try {
      const {id}=await session.commit(tx=>tx.createConversation({ownership:{kind:'ownerless'}}),context);
      const queue=()=>({steeringMode:'one-at-a-time',followUpMode:'one-at-a-time'});
      const submissions=new Submissions(session,now,queue,()=>{resumes++;});
      const conversation=new ConversationImpl(id,{storage,harness:session,submissions,now});
      const steps=[];
      const revisions=new Map();
      // Wall-clock times and database IDs differ from Vroom. Compare the
      // role, content, originating action and commit position of each message.
      function project(view) {
        const active=view.entries.filter(e=>e.model!==undefined);
        assert.deepEqual(view.messages,active.flatMap(e=>e.model));
        assert.equal(view.messages.length,active.length);
        const resetRevision=view.head ? revisions.get(view.head.id) : 0;
        if (view.head) {
          assert.ok(ResetEntry.is(view.head));
          assert.equal(view.head.head,view.head.id);
          assert.ok(resetRevision);
        }
        const messages=view.messages.map(({role,content},i)=>{
          const entry=active[i];
          assert.ok(ResetEntry.is(entry) || UserEntry.is(entry));
          const revision=revisions.get(entry.id);
          assert.ok(revision);
          return {action:ResetEntry.is(entry)?'reset':'message',revision,role,message:content};
        });
        return {resetRevision,messages};
      }
      for (const input of actions) {
        const revision=steps.length+2; // The Vroom creation is revision one.
        const {action,message}=input;
        const previous=resumes;
        if (action==='reset') {
          await conversation.reset(message,context);
          assert.equal(resumes,previous+1);
        } else {
          await conversation.commit(tx=>tx.appendEntry(UserEntry,id,{
            model:[{role:'user',content:message,timestamp:now()}],
          }),context);
        }
        const view=await conversation.context(context);
        const entry=view.entries.at(-1);
        assert.equal(entry.kind,action==='reset'?'pi.reset':'pi.user');
        assert.ok(!revisions.has(entry.id));
        revisions.set(entry.id,revision);
        const result=project(view);
        if (action==='reset') {
          assert.equal(view.head.id,entry.id);
          assert.deepEqual(view.head.model,message===undefined ? undefined :
            [{role:'user',content:message,timestamp:tick}]);
          assert.deepEqual(view.messages,view.head.model??[]);
        }
        steps.push({input,entryId:entry.id,revision,result});
        tick++;
      }
      // Re-read every old boundary after the last write. The saved result
      // comes from the live view and must agree with a fresh historical read.
      for (const step of steps) {
        const historical=await conversation.context(context,{at:step.entryId});
        assert.deepEqual(project(historical),step.result);
      }
      scenarios.push({name,steps});
    } finally {
      await session.close(context);
    }
  }
  await run('clear and hand off',[note('Draft'),reset(),reset('carry on'),note('Review the draft')]);
  await run('replace and clear',[reset('Roadmap'),note('Phase one'),reset('Phase two\nRésumé ✓'),
    reset('Decision log'),reset(),note('New scope'),reset()]);
  await run('clear an empty conversation',[reset(),reset(),note('A new start')]);
  return {revision,scenarios};
}
