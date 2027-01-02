// Invoke the unmodified database, server and search assertions. Trace only
// public operations. Random generations become per-case ordinal fences.
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {evaluate,save} from './lib-pinned-roam.mjs';
import {assertions,Database,plugin,serverAdapter} from './lib-pinned-search.mjs';

const cases=[],terms=[];
let steps,generations;
const record=event=>{
  steps.push(JSON.parse(JSON.stringify(event,(key,v)=>{
    if(key!=='generation')return v;
    if(!generations.has(v))generations.set(v,generations.size+1);
    return generations.get(v);
  })));
};
class TracedDB {
  constructor(path,phase){
    const op='open';
    try{this.inner=new Database(path,phase)}
    catch(e){record({op,phase,denied:true});throw e}
    record({op,phase});
  }
  close(){this.inner.close()}
}
for(const op of ['bookmark','index','trim','remove','matches','history','visibleMatches','matchingSessions']){
  TracedDB.prototype[op]=function(...args){
    const input=op==='bookmark'?{session:args[0],conversation:args[1]}:args[0];
    try{
      const answer=this.inner[op](...args);
      record({op,input,answer});
      return answer;
    }catch(e){record({op,input,denied:true});throw e}
  };
}
class VersionDB extends DatabaseSync{
  exec(text){
    if(text==='PRAGMA user_version = 0')record({op:'incompatible'});
    return super.exec(text);
  }
}
const match=evaluate(plugin('history-query.ts'),{},'historyMatch');
const harness={SearchDatabase:TracedDB,DatabaseSync:VersionDB,testServer:serverAdapter(TracedDB,record),
  thingsStore:async host=>host.things,
  historyMatch(text){const result=match(text);terms.push({text,match:result??''});return result}};
for(const file of ['history-query.test.ts','database.test.ts','server-install.test.ts','server-reload.test.ts',
  'server.test.ts','session-search.test.ts']){
  await assertions(file,harness,()=>{steps=[];generations=new Map()},
    (file,title)=>cases.push({file,title,steps}));
}
assert.equal(cases.length,18);
assert.equal(terms.length,6);
save('internal/roomsearch/testdata/pi-search-storage.json',{terms,cases});
console.log('Pi search storage',cases.length,'assertion groups,',cases.flatMap(x=>x.steps).length,'operations,',terms.length,'query translations');
