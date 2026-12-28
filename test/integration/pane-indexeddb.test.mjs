import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import '../../hashish/internal/canvas/indexeddb.js';

const source=readFileSync(new URL('../../hashish/internal/canvas/indexeddb.js',import.meta.url),'utf8');
const bytes=Buffer.from(source.match(/atob\('([^']+)'\)/)[1],'base64');
const module=new WebAssembly.Module(bytes);
const {exports:v}=new WebAssembly.Instance(module);
const flags=[false,true];
function combinations(n,check) {
  for (let i=0;i<2**n;i++) check(...Array.from({length:n},(_,bit)=>!!(i&(1<<bit))));
}

test('V IndexedDB decisions use a bounded, self-contained module and require explicit storage',async()=>{
  assert.ok(bytes.length<=10240);
  assert.equal(createHash('sha256').update(bytes).digest('hex'),source.match(/SHA-256 (\w+)/)[1]);
  assert.deepEqual(WebAssembly.Module.imports(module),[]);
  assert.equal(Object.keys(v).filter(k=>k.startsWith('idb_')).length,16);
  await assert.rejects(VroomIndexedDb.open(''),/name/);
  await assert.rejects(VroomIndexedDb.open('example'),/not available/);
});

test('only an existing task or submission of the same type may be replaced',()=>{
  for (let k=-1;k<=6;k++) for (let s=-1;s<=6;s++) for (let p=-1;p<=6;p++) {
    const conflict=n=>n!==0&&(!(k===3||k===4)||k!==n);
    assert.equal(v.idb_claim(k,s,p),k<1||k>5?-3:conflict(s)?-1:conflict(p)?-2:0);
  }
  combinations(5,(...f)=>assert.equal(!!v.idb_match(...f),f.every(Boolean)));
});

test('batch decisions, document retention, revision and copy validation match the truth tables',()=>{
  combinations(3,(a,b,c)=>{
    assert.equal(!!v.idb_command(a,b,c),!(c?b:a));
    assert.equal(v.idb_revision(a,b,c),!a?0:!b?-2:!c?-1:0);
    assert.equal(v.idb_cleanup(a,b,c),!a?0:c?2:b?1:0);
    assert.equal(v.idb_read(a,b,c),a&&!b?-1:c?1:0);
    assert.equal(v.idb_parent(a,b,c),!a?0:b&&!c?1:-1);
    assert.equal(!!v.idb_refuse(a,b,c),a&&!b&&!c);
  });
  combinations(4,(a,b,c,d)=>assert.equal(v.idb_document(a,b,c,d),d?-3:a===b?-2:c?-1:0));
  combinations(2,(a,b)=>{
    assert.equal(v.idb_live_change(a,b),Number(a)-Number(b));
    assert.equal(!!v.idb_current_only(a,b),!a||b);
  });
  for (const n of [-1,0,1,2]) assert.equal(!!v.idb_unique(n),[0,1].includes(n));
  combinations(6,(...f)=>{
    assert.equal(!!v.idb_copy(...f),f.every(Boolean));
    const [reserved,array,index,within,own,write]=f;
    assert.equal(!!v.idb_path(...f),!reserved&&(!array||(index&&within))&&(own||write));
  });
});

test('receipt counts and persisted counters handle exhaustion without truncation',()=>{
  const end=2n**53n;
  const counters=[-1n,0n,1n,2n,end-1n,end,end+1n,2n**63n-1n];
  for (const i of counters) for (const s of counters)
    assert.equal(!!v.idb_metadata(i,s),i>=2n&&i<=end&&s>=1n&&s<=end);
  assert.equal(v.memory_next_id(end-1n,end-1n),end);
  assert.equal(!!v.memory_can_mint(false,end),false);
  for (const complete of flags) for (const abort of flags)
    for (const requested of [-1,0,1,8,2147483647]) for (const stored of [-1,0,1,8,9,2147483647])
      assert.equal(v.idb_receipts(complete,abort,stored,requested),
        complete&&!abort&&stored>0&&stored<=requested?stored:0);
});
