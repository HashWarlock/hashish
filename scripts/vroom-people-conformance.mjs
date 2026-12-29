// Run the pinned people test callbacks against Pi's PeopleWrites. Only
// transactions, ID allocation and test-host plumbing are local substitutes.
// The V replay uses actual UUIDv7s, Chord commits and server handovers.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
assert.ok(repo && ['--check', '--write'].includes(mode) && process.argv.length === 4);
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.equal(revision, '24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source = path => execFileSync('git', ['--no-replace-objects', '-C', repo, 'cat-file',
  'blob', revision + ':apps/roam/' + path], { encoding:'utf8', env:{...process.env, GIT_NO_LAZY_FETCH:'1'} });
function part(text, from, until) {
  const i=text.indexOf(from), end=until ? text.indexOf(until, i+from.length) : text.length;
  assert.ok(i>=0 && end>i, 'missing pinned section '+from);
  return text.slice(i,end);
}
function compile(code, bindings, result) {
  const js = stripTypeScriptTypes(code.replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings), '"use strict";\n'+js+'\nreturn '+result)(...Object.values(bindings));
}
const contract=source('src/things/contract.ts'), people=source('src/things/people.ts');
const roles=source('src/things/role-rows.ts'), storeCode=source('src/things/store.ts');
const identities=source('src/api/v1/testing/identities.ts');
const suite=source('test/things/people.test.ts');
const THINGS={kind:'plugin',plugin:'pi.things'}, ThingsStore={};
const keys={persons:['person'],groups:['group'],groupMembers:['group','person','sourceKey'],
  workspaces:['workspace'],things:['thing'],places:['thing'],roles:['at','partyKey'],elevations:['at','partyKey'],invites:['invite'],marks:['person'],owner:['mark'],enrollments:['plugin','provider','scope','subject']};
const tables=Object.fromEntries(Object.keys(keys).map(k=>[k,k]));
const compare=(a,b)=>a<b?-1:a>b?1:0;
const where=predicate=>predicate(new Proxy({},{get:(_,field)=>field}));
const bindings={
  THINGS, ThingsStore, THINGS_PLUGIN:'pi.things', Groups:'groups', GroupMembers:'groupMembers',
  asThing:x=>x, asWorkspace:x=>x, admin:'admin', editor:'editor', sessionOf:x=>x, NOT_ARCHIVED:0, invalid:()=>Error('invalid'), messages:{message:key=>key},
  eq:(key,value)=>row=>row[key]===value, and:(a,b)=>row=>a(row)&&b(row),
  query:()=>({where}), uuidv7:()=>active.mint(),
};
const pi=compile([
  part(contract,'export function takenByRemoveMember','/**\n * Whom a role row'),
  part(contract,'export const AGENT_KEY_PREFIX','/** The beginning of a thing'),
  part(contract,'export function managedByKey','/** The manager whose key'),
  part(people,'const ENROLLMENT =','export type PeopleTables'),
  part(people,'export class PeopleWrites'),
  part(roles,'export class RoleWrites','/** Where a role row is written'),
  part(identities,'export function owner','/** A test server'),
].join('\n'),bindings,'{PeopleWrites, RoleWrites, setOwnerRefusal, takenByRemoveMember, owner, person}');
// Keep the store's paired owner flag and Admin write verbatim.
const ownerWrite = part(storeCode,'if (!(await people.setOwner','\n\t\t\t\t\t},');
const ctx={};
const cases=[];
let active;
const json=JSON.stringify;
async function world() {
  const minted=[],steps=[],reads=[];
  const rows=Object.fromEntries(Object.keys(keys).map(k=>[k,new Map()]));
  const key=(table,obj)=>keys[table].map(name=>obj[name]).join('\0');
  const list=table=>[...rows[table]].sort(([a],[b])=>compare(a,b)).map(([,value])=>value);
  const tx={
    get:(table,obj)=>rows[table].get(key(table,obj)),
    put:(table,obj)=>rows[table].set(key(table,obj),{...obj,...(table==='roles'?{archivedAt:0}:{})}),
    update(table,query,change){ const row=tx.get(table,query); assert.ok(row);tx.put(table,{...row,...change}); },
    delete:(table,obj)=>rows[table].delete(key(table,obj)),
    rows:(table,test)=>list(table).filter(test),
  };
  const personOps=new pi.PeopleWrites(tables), roleOps=new pi.RoleWrites(tables);
  const readPerson=({person,name,owner,madeBy})=>({person,name,owner:owner===1,madeBy});
  const readGroup=({group,name,managedBy})=>({group,name,managedBy});
  const readMembership=({group,person,source})=>({group,person,source});
  const allPeople=()=>list('persons').map(readPerson);
  const allGroups=()=>list('groups').map(readGroup);
  const allMemberships=()=>list('groupMembers').map(readMembership);
  const page=f=>({page:async(args,limit)=>({items:f(args).slice(0,limit)})});
  const record=(method,args,answer=null,refused=false)=>{
    steps.push({method,args:json(args),answer:json(answer),minted:minted.length,refused});
    return answer;
  };
  const store={
    persons:{owners:page(()=>allPeople().filter(p=>p.owner)),
      one:page(({person})=>allPeople().filter(p=>p.person===person))},
    groups:{ofIds:page(({groups})=>allGroups().filter(g=>groups.includes(g.group)))},
    groupMembers:{one:page(({group,person})=>allMemberships().filter(r=>r.group===group&&r.person===person)),
      ofPerson:page(({person})=>allMemberships().filter(r=>r.person===person))},
    async machineOwner(){
      const person=tx.get('owner',{mark:'owner'}).person;
      return record('machineOwner',{}, {person,name:tx.get('persons',{person}).name});
    },
    async setRole(args) {
      const {workspace,thing,...row}=args;
      await roleOps.put(tx,{...row,at:thing??workspace,extras:[]});
      return record('setRole',args);
    },
    async setOwner(args) {
      try {
        pi.setOwnerRefusal({persons:{get:q=>tx.get('persons',q)}},args,tx.get('owner',{mark:'owner'}).person);
        const apply=compile('async function apply(tx, people, roles, world, person, owner){'+ownerWrite+'}',{},'apply');
        await apply(tx,personOps,roleOps,{pi:'pi'},args.person,args.owner);
        return record('setOwner',args);
      } catch(error) {
        if(error.message!=='invalid') throw error;
        record('setOwner',args,null,true);
        throw error;
      }
    },
  };
  for (const name of ['createPerson','renamePerson','makeGroup','renameGroup','addToGroup','removeMember',
    'setSourceGroups','removeFromGroup']) store[name]=async args=>record(name,args,await personOps[name](tx,args));
  async function open() {
    const result=await personOps.ensureOwner(tx,'ann');
    if(result.kind==='made')await roleOps.systemRow(tx,{kind:'owner',pi:'pi',person:{kind:'person',person:result.person}});
    else record('restart',{});
  }
  const query=(name,args,items)=>reads.push({name,keys:json(args),expected:items.map(x=>json(x))});
  active={
    host:{get:async type=>{assert.equal(type,ThingsStore);return store;},
      root:run=>run({get:async()=>store})},
    rows:list, reload:open, close:()=>{},
    tx, steps, minted, record, personOps, roleOps, store, allPeople, allGroups, allMemberships,
    // Deterministic wire placeholders. V separately checks version, variant
    // and the strict ordering of every ID generated during the replay.
    mint() {
      const id='00000000-0000-7000-8000-'+(minted.length+1).toString(16).padStart(12,'0');
      minted.push(id);return id;
    },
    finish(title) {
      query('persons',{},allPeople());
      for(const row of allPeople()){
        const {person}=row;
        query('person',{person},[row]);
        query('groupsOf',{person},allMemberships().filter(r=>r.person===person));
      }
      for(const row of allGroups()){
        const {group}=row;
        query('group',{group},[row]);
        query('membersOf',{group},allMemberships().filter(r=>r.group===group).map(({person,source})=>
          ({person,name:tx.get('persons',{person}).name,source,removable:pi.takenByRemoveMember(source)})));
      }
      for (const at of ['family','pi']) query('rolesAt',{at},list('roles').filter(r=>r.at===at)
        .map(({at,party,role,extras,source,by})=>({at,party,role,extras,source,by})));
      cases.push({title,minted,steps,reads});
    },
  };
  await open();
  return active;
}
// The signed-in group replay uses these same pinned writes and transaction.
export {source,part,compile,world,revision,mode,bindings,tables,pi as peopleApi};
async function peopleSuite() {
const tests=[];
let before,after;
compile(part(suite,'const BY:'),{assert,context:ctx,ThingsStore,world,THINGS:{name:THINGS.plugin},
  ids:{plugin:id=>id,person:id=>id,thing:id=>id},
  describe:(_,f)=>f(),it:(title,fn)=>tests.push({title,fn}),beforeEach:fn=>before=fn,afterEach:fn=>after=fn},'null');
assert.equal(tests.length,5);
for(const test of tests){
  await before();
  try {await test.fn();active.finish(test.title);} finally {await after();}
}
// Additional upstream helper and owner transitions beyond the five tests.
for (const managed of [false,true]){
  const w=await world(), s=await w.host.get(ThingsStore);
  const machine=await pi.owner(w,ctx);
  const p=await pi.person(w,{name:'Leo',in:['family','pi']},ctx);
  await s.renamePerson({person:p.person,name:'Lee'});
  await assert.rejects(s.setOwner({person:machine.person,owner:false}),/invalid/);
  await s.setOwner({person:p.person,owner:false});
  await s.setOwner({person:p.person,owner:true});
  await s.setOwner({person:p.person,owner:true});
  if(managed) {
    await s.setOwner({person:p.person,owner:false});
    const person=await s.createPerson({name:'Synced',madeBy:{...THINGS,name:'enrollment/example.people'}});
    await assert.rejects(s.setOwner({person,owner:true}),/invalid/);
  }
  await w.reload();
  w.finish(managed?'Remove flag and preserve workspace access':'Promote owner and preserve workspace access');
}
const out=new URL('../hashish/testing/testdata/pi-people.json',import.meta.url);
const expected=json({revision,cases})+'\n';
if(mode==='--write') writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Pinned people reference differs');
console.log('People:',tests.length,'original tests,',cases.length,'traces,',
  cases.flatMap(c=>c.steps).length,'steps,',cases.flatMap(c=>c.reads).length,'reads');
}
if(import.meta.main) await peopleSuite();
