// Node 24. Run the pinned Session cache directly. The callbacks below stand
// in for serial storage reads, including errors and historical fork results.
import {sessionReference} from './vroom-session-reference.mjs';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-conversation-tails-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
const root = revision+':packages/durable';
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/durable'].tree);
const source = git('cat-file','blob',root+'/src/session/conversation-tails.ts');
const js = stripTypeScriptTypes(source,{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const { ConversationTails } = await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const rootWrite = id => ({type:'conversation',value:{id}});
const fork = (id,conversationId,at) => ({type:'conversation',value:{id,parent:{conversationId,at}}});
const entry = (conversationId,id,head,fields={}) => ({
  type:'entry',value:{id,conversationId,kind:head?'summary':'note',...(head?{head}:{}),...fields}
});
const unrelated = {type:'document.retire',id:200};
const history = {
  data:{why:'Keep the threshold',nested:[null,{approved:true,plan:['design','review']}]},
  byTaskId:9,
  model:[{role:'user',content:'Plan',timestamp:123}],
  edits:[{target:4,action:'omit'}],
};
// Project IDs to V field names. Preserve the remaining entry JSON verbatim.
function record(value) {
  if (value === undefined) return undefined;
  const {id,conversationId,kind,head,...fields} = value;
  return {id,conversation_id:conversationId,kind,head,fields};
}
function write({type,value}) {
  if (type === 'entry') return {kind:type,entry:record(value)};
  if (type === 'conversation') return {kind:type,id:value.id,
    parent:value.parent && {conversation_id:value.parent.conversationId,at:value.parent.at}};
  return {kind:'unrelated'};
}
function frozen(object) {
  if (object === null || typeof object !== 'object') return;
  assert.ok(Object.isFrozen(object));
  for (const value of Object.values(object)) frozen(value);
}
const apply = (...writes) => ({action:'apply',writes});
const peek = id => ({action:'peek',id});
const latest = (id,read_id,fail=false) => ({action:'latest',id,read_id,fail});
const marker = (id,cutoff,read_marker,fail=false) => ({action:'marker',id,cutoff,read_marker,fail});
const fill = (first,count,plain=false) => ({action:'fill',first,count,plain});
const series = [];
async function trace(name,commands) {
  const tails = new ConversationTails();
  const steps = [];
  for (const input of commands) {
    const {action,id,cutoff,read_id,read_marker,writes,fail} = input;
    let reads = 0, result, found, failed;
    const read = async () => {
      reads++;
      if (fail) throw Error('storage unavailable');
      return action === 'latest' ? read_id : read_marker;
    };
    try {
      switch (action) {
        case 'apply':
          tails.apply(writes);
          for (const w of writes) if (w.type==='entry' && w.value.head) frozen(w.value);
          break;
        case 'peek': {
          const known = tails.peek(id);
          result = known === undefined ? -1 : known ?? 0;
          break;
        }
        case 'latest': result = (await tails.latest(id,read)) ?? 0; break;
        case 'marker':
          found = await tails.marker(id,cutoff,read);
          if (found && (!reads || cutoff===undefined)) frozen(found);
          break;
        case 'fill':
          for (let i=input.first;i<input.first+input.count;i++)
            tails.apply(input.plain ? [entry(i,i*2)] : [entry(i,i*2),entry(i,i*2+1,i*2)]);
          break;
        default: throw Error('unknown action');
      }
    } catch (error) {
      if (!fail || error.message !== 'storage unavailable') throw error;
      failed = true;
    }
    steps.push({...input,writes:writes?.map(write),read_marker:record(read_marker),reads,failed,
      result,found:record(found),size:tails.size,markers:tails.markers});
  }
  series.push({name,steps});
}

await trace('latest entry and read failures',[
  peek(1),latest(1,undefined,true),peek(1),latest(1,5),latest(1,undefined,true),
  apply(entry(1,9),unrelated),peek(1),latest(1,undefined,true),latest(2),peek(2),
  latest(2,99),apply(entry(2,15)),latest(2,undefined,true),
]);
await trace('empty root and inherited fork',[
  apply(rootWrite(2)),peek(2),latest(2,undefined,true),marker(2,undefined,undefined,true),
  apply(entry(2,4),entry(2,5,4,history),fork(3,2,5),entry(2,6,6)),
  peek(3),latest(3,5),marker(3,5,entry(2,5,4,history).value),
  apply(entry(2,7,6),entry(3,8)),marker(3),peek(3),marker(2),
  apply(entry(3,9,5),entry(3,10)),marker(3),peek(3),marker(3,5,entry(2,5,4).value),marker(3),
]);
await trace('marker cutoff and recency',[
  apply(rootWrite(1),entry(1,10),entry(1,11,10),entry(1,14)),
  marker(1),marker(1,12),marker(1,11),marker(1,10),marker(1,10),marker(1,9,undefined,true),
  marker(1),peek(1),apply(entry(1,16,16,history)),marker(1),marker(1,13,entry(1,11,10).value),marker(1),
]);
await trace('cutoff when latest is unknown or empty',[
  marker(7,4,entry(7,3,1).value),marker(7,4,entry(7,3,1).value),peek(7),
  latest(7,8),marker(7,5,entry(7,3,1).value),marker(7,8,entry(7,8,3,history).value),marker(7),
  latest(8),marker(8,0),marker(8,undefined,undefined,true),
  marker(9,undefined,undefined,true),marker(9),marker(9,4,undefined,true),
  marker(10,undefined,entry(10,13,12,history).value),marker(10,14),peek(10),
]);
await trace('independent eviction with marker hits and non-touching peek',[
  fill(1,5000),peek(904),peek(905),latest(905),peek(906),marker(4745),latest(4746),
  fill(5001,1),peek(905),peek(906),peek(907),marker(4745),marker(4746,undefined,undefined,true),
  marker(4747,1),fill(5002,1),marker(4747),marker(4748,undefined,undefined,true),peek(907),
  latest(906,1813),peek(908),peek(906),
]);
await trace('non-marker appends leave empty marker knowledge intact',[
  apply(rootWrite(1)),fill(2,4096,true),peek(1),marker(1,undefined,undefined,true),
  latest(1),peek(2),marker(2),marker(2,5),apply(entry(1,9100,9100)),marker(1),
]);
const path = new URL('../hashish/internal/durable/testdata/pi-conversation-tails.json',import.meta.url);
const lines = series.map(({name,steps})=>'    {"name":'+JSON.stringify(name)+',"steps":[\n      '+
  steps.map(item=>JSON.stringify(item)).join(',\n      ')+'\n    ]}');
const text = '{\n  "revision":"'+revision+'",\n  "series":[\n'+lines.join(',\n')+'\n  ]\n}\n';
if(mode==='--write')writeFileSync(path,text);
else assert.equal(readFileSync(path,'utf8'),text,'Conversation tails fixture differs from pinned Pi');
const steps = series.flatMap(item=>item.steps);
console.log('Durable conversation tails:',series.length,'traces,',steps.length,'steps,',
  steps.reduce((n,s)=>n+s.reads,0),'storage reads,',
  steps.reduce((n,s)=>n+(s.count??0)+(s.action==='apply'),0),'commit batches',mode);

// Run a real writable session and a fresh read-only Session over the same
// storage. Admit the actual committed writes into each V backend in order.
const {SessionImpl,MemoryStorage,range,context}=await sessionReference(git,revision);
const live=[];
class RecordingStore extends MemoryStorage {
  async commit(batches,receive,ctx) {
    return super.commit(batches,(index,sequence)=>{
      live.push({sequence,writes:batches[index]});
      receive(index,sequence);
    },ctx);
  }
}
const db=new RecordingStore(), now=()=>live.length+1;
const session=new SessionImpl(db,now);
const reader=new SessionImpl(db,now,undefined,undefined,true);
const ownerless={ownership:{kind:'ownerless'}};
const commit=fn=>session.commit(fn,context);
const user=(text)=>({kind:'pi.user',model:[{role:'user',content:text,timestamp:now()}]});
const append=(id,record)=>commit(tx=>tx.appendEntry(id,record));
const branch=(id,at)=>commit(tx=>tx.forkConversation(id,at,ownerless));
const capture=(s,id,at)=>s.readOnLine(storage=>range.captureContextBounds(s,storage,id,context,at));
async function inspect(conversationId,at){
  const bounds=await capture(session,conversationId,at);
  assert.deepEqual(bounds,await capture(reader,conversationId,at));
  const view=await range.readContext(session,db,conversationId,context,at);
  assert.deepEqual(view,await range.readContext(reader,db,conversationId,context,at));
  assert.equal(reader.knownLatestEntryId(conversationId),undefined);
  if(at===undefined)assert.equal(session.knownLatestEntryId(conversationId),bounds?.tail??null);
  live.push({conversationId,at,bounds:bounds?{...bounds,head:bounds.head??null}:null,view:{...view,head:view.head??null}});
}
try{
  const {id}=await commit(tx=>tx.createConversation(ownerless));
  await inspect(id);
  const first=await append(id,user('Review Billing'));
  await inspect(id);
  const recent=await append(id,user('Confirm the release window'));
  await inspect(id);
  const marker=await append(id,{kind:'pi.summary',head:recent.id,model:[{role:'user',content:'Approved for review'}],
    data:{source:[first.id]}});
  await inspect(id);
  await inspect(id,first.id);
  await inspect(id,marker.id);
  await inspect(id);
  const {id:child}=await branch(id,marker.id);
  await inspect(child);
  const {id:early}=await branch(id,recent.id);
  await inspect(early);
  const reset=await append(id,{kind:'pi.reset',head:'self'});
  await inspect(id);
  await inspect(id,marker.id);
  await inspect(child);
  await inspect(early);
  const last=await append(child,user('Separate review'));
  await inspect(child);
  await inspect(child,recent.id);
  await inspect(id);
  await inspect(early);
  await assert.rejects(capture(session,child,reset.id),/not visible/);
  await assert.rejects(capture(reader,child,reset.id),/not visible/);
  live.push({conversationId:child,at:reset.id,invalid:true});
  await commit(async tx=>{
    await tx.appendEntry(child,{kind:'pi.summary',head:last.id});
    await tx.appendEntry(early,user('Earlier fork'));
    await tx.appendEntry(id,user('After reset'));
    await tx.appendEntry(child,user('Follow up'));
  });
  const {id:grandchild}=await branch(child,last.id);
  for(const target of [id,child,early,grandchild]){
    await inspect(target);
    await inspect(target,first.id);
    await inspect(target);
  }
}finally{
  await reader.close(context);
  await session.close(context);
}
const output=new URL('../hashish/internal/durable/testdata/pi-session-tails.json',import.meta.url);
const raw='{"revision":"'+revision+'","steps":[\n  '+live.map(x=>JSON.stringify(x)).join(',\n  ')+'\n]}\n';
if(mode==='--write')writeFileSync(output,raw);
else assert.equal(readFileSync(output,'utf8'),raw,'Live tail reads differ from pinned Pi');
console.log('Live conversation tails',live.filter(x=>x.writes).length,'commits,',
  live.filter(x=>x.view).length,'pairs of cached and uncached reads, one denied cutoff',mode);
