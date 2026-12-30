// Run every test in Pi's route file. Capture each input read or written,
// including format failures, so V checks the same behavior independently.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {routes,unpack,format} from './lib-pinned-page.mjs';

const tests=[], inputs=new Set(), names=[], invalid=[];
const identity=s=>s;
const scope={
  assert,describe:(_,run)=>run(),it:(name,run)=>tests.push({name,run}),
  ids:{group:identity,workspace:identity,view:identity,modalRoute:identity},
  RESERVED_SEGMENTS:routes.RESERVED_SEGMENTS,
  VIEW_ID:{test(value) {
    const valid=routes.VIEW_ID.test(value);
    names.push({value,valid});
    return valid;
  }},
};
for(const op of ['routeOf','modalRouteOf','pageOf']) scope[op]=input=>{
  inputs.add(input);
  return routes[op](input);
};
for(const op of ['homePath','targetPath','atPath','modalRoutePath']) scope[op]=(...args)=>{
  try {
    const output=routes[op](...args);
    inputs.add(output);
    return output;
  } catch(err) {
    const piece=op==='homePath'?args[0]:op==='atPath'?args[0].piece:args[op==='targetPath'?3:2];
    invalid.push({op,piece});
    throw err;
  }
};
evaluate(source('test/route.test.ts'),scope);
assert.equal(tests.length,21);
for(const t of tests) await t.run();
assert.equal(invalid.length,12);
const addresses=[...inputs].map(input=>{
  const read=routes.routeOf(input), modal=routes.modalRouteOf(input), page=routes.pageOf(input);
  return {input,route:unpack(read),canonical:format(read),page,
    modal:{kind:modal.kind,id:modal.modalRoute ?? '',piece:modal.piece ?? []},
    overlay:modal.kind==='modal-route'?routes.modalRoutePath(page,modal.modalRoute,modal.piece):''};
});
assert.ok(addresses.length>80 && names.length>=19);
save('internal/roomregistry/testdata/pi-page-routes.json',
  {checks:tests.map(t=>t.name),addresses,names,invalid,reserved:[...routes.RESERVED_SEGMENTS].sort()});
console.log('PASS',tests.length,'Pi page route tests,',addresses.length,'addresses,',names.length,
  'view identifiers and',invalid.length,'format refusals');
