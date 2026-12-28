// Differential oracle. Execute Pi's pinned SearchDatabase with its actual
// query builders, FTS ranking, snippet rules and cursor storage. The only
// host stub is the Roam error factory. All inputs here are valid and local.
import assert from 'node:assert/strict';
import {mkdtempSync, rmSync, statSync, writeFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {DatabaseSync} from 'node:sqlite';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

export async function pinnedDatabase(source, moduleURL) {
  const base = 'apps/roam/plugins/search/';
  const database = source(base + 'database.ts')
    .replace('"@earendil-works/pi-roam/v1"', JSON.stringify(moduleURL(
      'export function invalid(_, message) { return new Error(message) }')))
    .replace('"./history-query.ts"', JSON.stringify(moduleURL(source(base + 'history-query.ts'))))
    .replace('"./message-query.ts"', JSON.stringify(moduleURL(source(base + 'message-query.ts'))));
  const {SearchDatabase} = await import(moduleURL(database));
  return SearchDatabase;
}

export async function compareDatabase(source, moduleURL, fixture) {
  const SearchDatabase = await pinnedDatabase(source, moduleURL);
  if (process.env.HASHISH_SEARCH_BENCH === '1') measure(SearchDatabase);
  const root = mkdtempSync(join(tmpdir(), 'hashish-search-pi-'));
  const sessions = ['aa', 'bb'].map(id => id.repeat(4) + '-abcd-4abc-8abc-0123456789ab');
  const messages = [
    [0, 'user', 'A weekend handoff needs dispatch approval.'],
    [1, 'assistant', 'A weekend handoff needs dispatch approval.'],
    [0, 'assistant', 'Dispatch approval arrives after the delivery cutoff.'],
    [0, 'user', 'Please check AC-2(1) and reset the access review.'],
    [1, 'user', 'Weekend handoff from the café. 新品 上架'],
    [0, 'user', 'north '.repeat(48) + 'dispatch cutoff ' + 'south '.repeat(60)],
    [0, 'assistant', 'Call the warehouse for a weekend handoff.'],
    [0, 'user', '星'.repeat(320) + ' weekend handoff ' + '星'.repeat(350)],
    [1, 'assistant', 'A weekend handoff needs dispatch approval.'],
    [0, 'user', 'Release 🚲 with "phased rollout" and rollback.'],
    [0, 'user', 'Audit a shipment and dispatch a courier.'],
  ];
  const rows = sessions.map(() => []);
  for (const [i,role,text] of messages) {
    const entry = rows[i].length + 2;
    const at = new Date(Date.UTC(2026,0,entry)).toISOString();
    rows[i].push({entry,role,text,at});
  }
  const path = join(root, 'reference.sqlite');
  let db;
  try {
    db = new SearchDatabase(path, 'startup');
    for (const [index,session] of sessions.entries()) {
      const {generation} = db.bookmark(session, 'main');
      const messages = rows[index].map(({entry,role,text,at}) => ({entry,role,text,messageAt:Date.parse(at)}));
      const batch = {session,conversation:'main',generation,after:0,through:messages.length+1,messages};
      assert.equal(db.index(batch).through,batch.through);
      assert.equal(db.index(batch).through,batch.through);
    }
    db.close();
    db = new SearchDatabase(path,'running');
    const queries = [];
    for (const query of ['weekend handoff', 'dispatch approval', 'dispatch cutoff', 'AC-2(1)',
                         'cafe', '新品', '"phased rollout"', 'a OR b', '---', '  ', 'dispatch\0approval']) {
      for (const limit of [1,36]) {
        const visible = db.visibleMatches({query,sessions,limit:limit+1});
        const hits = visible.slice(0,limit).map(({session,entry,role,snippet}) => ({id:session,revision:entry,role,snippet}));
        queries.push({query,room:'',limit,before:0,hits,more:visible.length>limit});
      }
    }
    for (const [query,before,limit] of [['"weekend handoff"',0,5],['week*',7,1],['dispatch',5,20],
          ['appro*',2,1],['dis*',0,1],['AC-2(1)',0,20],['shipment',0,20],['...',0,20],['星',0,5]]) {
      const room = sessions[0];
      const {hits,more,indexedThrough} = db.history({session:room,conversation:'main',query,before:before||undefined,limit});
      queries.push({query,room,limit,before,indexedThrough,more,
        hits:hits.map(({entry,role,snippet}) => ({id:room,revision:entry,role,snippet}))});
    }
    fixture('roomsearch/testdata/pi-search.json', {sessions,rows,queries});
    console.log('Roam SearchDatabase compared on',queries.length,'ranked pages');
  } finally {
    if (db) db.close();
    rmSync(root,{recursive:true,force:true});
  }
}

function sample(ns) {
  const sorted = [...ns].sort((a,b)=>a-b);
  const us = n => Math.round(n/1000);
  const at = p => us(sorted[Math.ceil(ns.length*p)-1]);
  return {p50Us:at(.5),p95Us:at(.95),p99Us:at(.99),ns};
}

// Run the two implementations serially, on identical rows and clocks.
// Pi measures the index alone. V includes local recovery checks and
// hydration from the authoritative Chord store. Neither includes login.
function measure(SearchDatabase) {
  const sessions = Array.from({length:16},(_,i)=>String(i).padStart(8,'0')+'-1111-4aaa-8bbb-111111111111');
  const rows = sessions.map((_,i)=>Array.from({length:64},(_,j)=>({
    entry:j+2,role:j%2?'assistant':'user',at:new Date(Date.UTC(2026,0,1,i,j)).toISOString(),
    text:(j%4?'Warehouse records':'Dispatch handoff')+' for order '+i+'-'+j+'. '+('Receiver confirmed receipt. '.repeat(8))+(j===63?'End of shift.':'')
  })));
  const queries = [
    {name:'product',query:'dispatch handoff',room:'',before:0,limit:36},
    {name:'history',query:'dispatch hand*',room:sessions[2],before:60,limit:12},
    {name:'noHit',query:'unknownterm',room:'',before:0,limit:36},
  ];
  const root = mkdtempSync(join(tmpdir(),'hashish-search-measure-'));
  const path = join(root,'pi.sqlite'), input=join(root,'work.json');
  const clock = process.hrtime.bigint;
  let db;
  try {
    const meta = new DatabaseSync(':memory:');
    const sqlite = meta.prepare('SELECT sqlite_version() AS version').get().version;
    meta.close();
    db = new SearchDatabase(path,'startup');
    const started = clock();
    for(const [i,session] of sessions.entries()) {
      const {generation} = db.bookmark(session,'main');
      const messages = rows[i].map(({entry,role,text,at})=>({entry,role,text,messageAt:Date.parse(at)}));
      db.index({session,conversation:'main',generation,after:0,through:65,messages});
    }
    const indexedNs = Number(clock()-started);
    const pi = queries.map(({query,room,before,limit})=>{
      const ns=[];
      let expected;
      for(let n=0;n<55;n++) {
        const start=clock();
        const hits = room ? db.history({session:room,conversation:'main',query,before,limit}).hits
          : db.visibleMatches({sessions,query,limit});
        const elapsed=Number(clock()-start);
        if(n>=5) ns.push(elapsed);
        const normalized=hits.map(hit=>[room||hit.session,hit.entry,hit.role,hit.snippet]);
        if(n===0) expected=normalized;
        else assert.deepEqual(normalized,expected);
      }
      return {ns,expected};
    });
    db.close();db=undefined;
    writeFileSync(input,JSON.stringify({sessions,rows,queries}),{flag:'wx'});
    const compiler=process.platform==='win32'?'.tools/v/v.exe':'.tools/v/v';
    const cc=process.env.HASHISH_CC || (process.platform==='darwin'?'clang':'gcc');
    const output = execFileSync(compiler,['-cc',cc,'hashish/internal/roomsearch/parity_test.v'],{
      encoding:'utf8',env:{...process.env,HASHISH_SEARCH_WORKLOAD:input},
    });
    const v=JSON.parse(output);
    const report={
      platform:process.platform,arch:process.arch,node:process.version,
      compiler:execFileSync(compiler,['version'],{encoding:'utf8'}).trim(),cc,
      rooms:sessions.length,messages:rows.flat().length,rounds:50,warmup:5,
      pi:{sqlite,indexedNs,indexBytes:statSync(path).size},
      vroom:{sqlite:v.sqlite,coldNs:v.coldNs,indexBytes:v.indexBytes},results:{}
    };
    for (const [i,{name,limit}] of queries.entries()){
      const {ns,hits}=v.runs[i];
      assert.equal(ns.length,report.rounds);
      assert.equal(hits.length,name==='noHit'?0:limit);
      assert.deepEqual(hits.map(h=>[h.id,h.revision,h.role,h.snippet]),pi[i].expected);
      report.results[name]={hits:hits.length,pi:sample(pi[i].ns),vroom:sample(ns)};
    }
    console.log('Vroom search measurements '+JSON.stringify(report));
  } finally {
    if(db) db.close();
    rmSync(root,{recursive:true,force:true});
  }
}
