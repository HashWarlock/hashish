// Execute upstream tests unmodified, with the installed registries and
// ordered facts captured at each call. All IDs here belong to fixtures.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

const apps = evaluate(source('src/things/app-order.ts'),{},
  '({pickApp,pickHomeApp,appOfLink,arrivalOf})');
const views = evaluate(source('src/things/view-order.ts'),{},
  '({openedView,ownViews,workspaceChoices,thingChoices,orderWorkspace,orderThing,orderParty})');
const registry = source('src/things/views.ts').split('\n').slice(339).join('\n');
assert.ok(registry.startsWith('export function registeredWorkspaceViews('));
const registeredWorkspaceViews = evaluate(registry,{},'registeredWorkspaceViews');
const cases = [], choices = [], tests = [];
const result = face => ({kind:face?.kind || 'none',id:face?.app?.id ?? face?.app ?? face?.view ?? '',
  from:face?.from ?? '',root:face?.root ?? ''});
const locations = rows => rows.map(r => ({workspace:r.workspace,app:r.opensWith?.kind === 'app' ? r.opensWith.app : ''}));
const listed = apps => ({loading:!apps,entries:[...apps?.byId.values() ?? []].map(({value:v}) =>
  ({id:v.id,settings:v.settingsPiece !== undefined,piece:v.settingsPiece ?? [],listed:v.listed}))});
function capture(op,registry,fields,output) {
  cases.push({op,registry:listed(registry),...fields,expected:result(output.face ?? output),
    path:output.path ?? [],segments:output.piece ?? []});
  return output;
}
const entry = e => ({id:e.id,nests:e.nests,narrowed:e.kinds!==undefined,kinds:e.kinds ?? []});
const wide = byId => [...byId.values()].map(e => entry(e.value));
function order(target,facts,tab,answer) {
  const options = target === 'workspace' ? views.workspaceChoices(facts,tab) :
    target === 'thing' ? views.thingChoices(facts) : facts.views;
  choices.push({query:{target,kind:facts.kind,tab:tab === 'tab',asked:facts.asked,
    preferred:facts.opensWith ?? '',own:(facts.own ?? facts.views).map(entry),
    wide:facts.wide ? wide(facts.wide.byId) : []},
    shown:options.map(e=>e.id),selection:answer.kind,selected:answer.entry?.id ?? ''});
  return answer;
}
const id = s=>s;
const scope = {
  describe:(_,run)=>run(),it:(name,run)=>tests.push({name,run}),
  assert,ids:{view:id,workspace:id,thing:id,kind:id},registeredWorkspaceViews,
  pickApp(face,rows,registry) {
    return capture('pick',registry,{face:result(face),rows:locations(rows)},apps.pickApp(...arguments));
  },
  pickHomeApp(asked,preferred,registry) {
    return capture('home',registry,{asked,preferred:preferred ?? '',pending:preferred===undefined},
      apps.pickHomeApp(...arguments));
  },
  appOfLink(from,target,own,registry) {
    return capture('link',registry,{face:result(from),target:target.kind,
      own:own?.kind === 'app' ? own.app : ''},apps.appOfLink(...arguments));
  },
  arrivalOf(at,rows,registry) {
    const out=apps.arrivalOf(...arguments);
    assert.equal(out.stray,false);
    assert.deepEqual(out.target,at.target);
    return capture('arrival',registry,{target:at.target.kind,face:result(at.face),from:at.from,
      piece:at.piece,rows:locations(rows)},out);
  },
  openedView(face) {
    const picked=views.openedView(face);
    choices.push({query:{target:'opening',asked:face.kind,preferred:face.app ?? face.view},selected:picked ?? ''});
    return picked;
  },
  orderWorkspace(facts,where) { return order('workspace',facts,where,views.orderWorkspace(...arguments)) },
  orderParty(facts) { return order('person',facts,'page',views.orderParty(facts)) },
  orderThing(facts) { return order('thing',facts,'page',views.orderThing(facts)) },
  workspaceChoices(facts,where) {
    order('workspace',facts,where,views.orderWorkspace(facts,where));
    return views.workspaceChoices(...arguments);
  },
  ownViews(rows,byId,kind) {
    const picked=views.ownViews(...arguments);
    choices.push({query:{target:'own',kind,own:rows.map(row => row.kind==='own' ? entry(row.entry) :
      {named:true,id:row.id}),wide:wide(byId)},shown:picked.map(e=>e.id)});
    return picked;
  },
};
for (const [file,n] of [['app-order',19],['view-order',8]]) {
  const start=tests.length;
  evaluate(source('test/things/'+file+'.test.ts'),scope);
  assert.equal(tests.length-start,n);
  for (const test of tests.slice(start)) await test.run();
}
assert.ok(cases.length>=19 && choices.length>=8);
save('internal/roomregistry/testdata/pi-page-order.json',{checks:tests.map(t=>t.name),cases,choices});
console.log('PASS',tests.length,'pinned page callbacks,',cases.length,'app decisions,',choices.length,'view decisions');
