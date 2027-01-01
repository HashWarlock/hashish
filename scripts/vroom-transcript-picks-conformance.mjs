// Replay Pi's original choice assertions and compare every value in a
// synthetic catalog, including loading, inherited and superseded choices.
// Pi source is MIT, docs/vroom/PI-LICENSE.
import assert from 'node:assert/strict';
import {evaluate,source} from './lib-pinned-roam.mjs';
import {replay} from '../test/integration/transcript-picks-fixture.mjs';
import '../hashish/internal/canvas/session.js';
import '../hashish/internal/canvas/reader.js';

const read=path=>source('plugins/transcript/'+path);
const {shownPick,levelPicked}=globalThis.VroomReader;
const references=evaluate(read('model-choice.ts'),{},'({shownPick,levelPicked})');
const callbacks=[];
evaluate(read('test/model-choice.test.ts'),{
  assert,ids:{thing:id=>id,model:id=>id},ModelProvider:{name:'provider'},
  describe:(_,run)=>run(),it:(name,run)=>{run();callbacks.push(name);},shownPick,levelPicked,
});
assert.equal(callbacks.length,3);
const choices=[];
for(const provider of ['a','b'])for(const model of ['small','large']){
  for(const thinking of globalThis.VroomSession.levels)choices.push({provider,model,thinking});
}
const rows=[undefined,null,...choices];
let levels=0,visibility=0;
for(const current of [null,...choices])for(const next of choices){
  assert.equal(levelPicked(current,next),references.levelPicked(current,next));
  levels++;
}
for(const first of rows)for(const second of rows)for(const saved of rows){
  const over=[first,second];
  const pending={choice:choices[0],over};
  const other=saved?{...saved}:saved;
  assert.equal(shownPick(pending,other),references.shownPick(pending,other));
  visibility++;
}
assert.equal(levels,812);
assert.equal(visibility,27000);
const page=await replay(read('test/model-choice.stand-ins.test.tsx'));
console.log(JSON.stringify({callbacks,levels,visibility,...page}));
