// Same actions for the pinned Roam class and the embedded V WebAssembly.
// Storage is synchronous, origin-local and deterministic, including faults.
export function area(limit=Infinity) {
  const rows=new Map();
  return {
    get length(){return rows.size;},
    key:i=>[...rows.keys()][i]??null,
    getItem:key=>rows.get(key)??null,
    removeItem:key=>rows.delete(key),
    setItem(key,text) {
      if (this.refused) throw new DOMException('Denied','SecurityError');
      if ((!rows.has(key) && rows.size>=limit) || text.includes('oversize'))
        throw new DOMException('Full','QuotaExceededError');
      rows.set(key,text);
    },
    snapshot:()=>[...rows].sort(([a],[b])=>a<b?-1:a>b?1:0),
  };
}

const parse=n=>Number.isInteger(n)?n:undefined;
const name='sample.panel';
const id=(part,owner='anna')=>'pi.page-slot:'+owner+':'+name+':'+part;
const seed=(store,part,value,extra={},owner)=>store.setItem(id(part,owner),
  JSON.stringify({version:1,lastUse:1,value,...extra}));

export async function runSlotScenarios({define,open}) {
  const cases=[];
  async function run(label,exercise,limit) {
    const storage=area(limit);
    let clock=100;
    const page=open(limit===0?undefined:storage,()=>++clock);
    const events=[];
    const declare=(version=1,options={})=>define(name,0,{version,parse,...options});
    const slot=declare();
    const at=(part='a',declaration=slot)=>page.handle(declaration,part);
    const learn=(person='anna')=>page.identify(person);
    const log=(...values)=>events.push(...values);
    await exercise({page,storage,slot,declare,at,learn,log});
    cases.push({label,events,records:storage.snapshot()});
    page.close?.();
  }
  await run('part identity, subscriptions and unsubscribe',async({page,declare,at,learn,log})=>{
    await learn();
    const a=at(), b=at('b'), second=at('a',declare());
    const off=a.subscribe(()=>log('change',a.read()));
    log(a===at(),a.set===at().set,a.read(),a.set(1),second.read(),second.set(1),b.read());
    off();
    log(a.set(v=>v+2),second.read(),b.read());
    second.remove();
    log(a.read(),page.handle(define('sample.other',9),'a').read());
  });
  await run('transient value shared on reload',({page,log})=>{
    const a=page.handle(define(name,1),'part');
    log(a.set(13),page.handle(define(name,2),'part').read(),page.handle(define(name,3),'').read());
  });
  for (const [label,text] of [
    ['read once and refresh lastUse','{"version":1,"lastUse":5,"value":15}'],
    ['wrong version','{"version":2,"lastUse":5,"value":3}'],
    ['parser refuses','{"version":1,"lastUse":5,"value":"x"}'],
    ['non-record','null'],['malformed JSON','{'],['missing timestamp','{"version":1,"value":5}'],
  ]) await run(label,async({storage,at,learn,log})=>{
    storage.setItem(id('x:y'),text);
    await learn();
    const a=at('x:y');
    log(a.read(),a.read());
  });
  for (const [label,limit,who] of [['early write',3,'anna'],['missing storage',0,'anna'],['anonymous',2,null]]) {
    await run(label,async({at,learn,log,storage})=>{
      const a=at();
      log(a.set(4),storage.length);
      await learn(who);
      log(a.read(),storage.length,a.set(v=>v+3));
    },limit);
  }
  await run('refused storage',async({storage,at,learn,log})=>{
    await learn();
    storage.refused=true;
    log(at().set(3),at().read());
  });
  await run('subscriber writes after storage',async({at,learn,log})=>{
    await learn();
    const a=at();
    a.subscribe(()=>{log(a.read());if (a.read()===3) a.set(4);});
    log(a.set(3),a.read());
  });
  await run('new version retires queued writes',async({at,declare,learn,log})=>{
    const old=at();
    log(old.set(7));
    const next=at('a',declare(2));
    await learn();
    log(next.read(),old.read(),old.set(5),next.set(2));
    old.remove();
  });
  await run('older declaration first used after newer',async({at,declare,learn,log})=>{
    await learn();
    const next=at('a',declare(2));
    log(next.set(2),at().set(1),at('b').set(1),next.read());
  });
  await run('rollback never revives old generation',async({at,declare,learn,log})=>{
    await learn();
    const old=at(), next=at('a',declare(2)), back=at('a',declare());
    log(back.set(7),next.set(8),old.set(9),at('b').set(10),back.read());
  });
  await run('skipped version cannot replace a newer declaration',async({at,declare,learn,log})=>{
    const first=at(),skipped=declare(2);
    const latest=at('a',declare());
    await learn();
    log(first.set(13),at('a',skipped).set(9),first.read(),latest.read());
  });
  for (const where of ['subscriber','updater']) await run('retire during '+where,async({at,declare,learn,log})=>{
    await learn();
    const first=at(),next=declare(2);
    const replace=()=>at('a',next).set(6);
    if (where==='subscriber') first.subscribe(replace);
    log(first.set(()=>{if (where==='updater') replace();return 5;}),first.read(),at('a',next).read());
  });
  await run('resolve delayed identity before notifying readers',async({storage,at,learn,log})=>{
    seed(storage,'a',1);seed(storage,'b',42);
    const a=at(), b=at('b');
    a.subscribe(()=>{log('a',a.read());b.set(n=>n+1);});
    b.subscribe(()=>log('b',b.read()));
    log(a.read(),b.read());
    await learn();
    await learn('other');
    log(a.read(),b.read());
  });
  await run('retire before a pending notification',async({storage,at,declare,learn,log})=>{
    seed(storage,'b',4);
    const a=at(),b=at('b');
    a.subscribe(()=>{log('a');at('b',declare(2)).set(2);});
    b.subscribe(()=>log('b'));
    await learn();
    log(b.read());
  });
  await run('last waiting setter chooses eviction class',async({at,declare,learn,log})=>{
    const earlier=at(),later=at('a',declare(1,{evict:'last'}));
    log(earlier.set(1),later.set(2));
    await learn();
  });
  await run('use parser of the first reader',async({storage,at,declare,learn,log})=>{
    seed(storage,'a',13);
    const a=at(),other=at('a',declare(1,{parse:v=>v+1}));
    await learn();
    log(other.read(),a.read());
  });
  for (const action of ['retire','set','remove']) await run('parser calls '+action,async({storage,at,declare,learn,log})=>{
    seed(storage,'a',9);
    const a=at('a',declare(1,{parse:v=>{
      if (action==='retire') at('a',declare(2)).set(41);
      if (action==='set') a.set(11);
      if (action==='remove') a.remove();
      return v;
    }}));
    await learn();
    log(a.read(),a.read(),a.set(6));
  });
  await run('queued remove frees room before set',async({storage,at,learn,log})=>{
    seed(storage,'keep',5);seed(storage,'delete',3);
    log(at().set(1));
    at('delete').remove();
    await learn();
  },2);
  for (const version of [1,2]) await run('queued set with opening version '+version,async({storage,at,learn,log})=>{
    seed(storage,'b',5,{version});seed(storage,'c',6,{lastUse:9});
    const b=at('b');
    log(at().set(4));
    await learn();
    log(b.read());
  },2);
  for (const when of ['early','later']) for (const replace of ['read','set','remove']) {
    await run(when+' eviction followed by '+replace,async({storage,at,learn,log})=>{
      seed(storage,'b',88);
      if (when==='later') await learn();
      const b=at('b');
      log(at().set(5));
      if (when==='early') await learn();
      if (replace==='set') log(b.set(2));
      if (replace==='remove') b.remove();
      log(b.read(),b.read());
    },1);
  }
  for (const mode of ['oldest','last','oversize']) await run('quota '+mode,async({storage,at,learn,log})=>{
    seed(storage,'first',1,mode==='last'?{evict:'last'}:{});
    seed(storage,'second',4,{lastUse:2});
    seed(storage,'peer',3,{},'other');
    storage.setItem('unrelated','preserve');
    await learn();
    log(at().set(mode==='oversize'?mode:12),at().read());
  },4);
  return cases;
}
