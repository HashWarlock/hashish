import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';

await import('../../hashish/internal/canvas/mentions.js');
const {rank,complete}=globalThis.VroomMentions;
const json=path=>JSON.parse(readFileSync(new URL('../../'+path,import.meta.url),'utf8'));
const {revision,labels,ranks,completions}=json('hashish/internal/roomfs/testdata/pi-mentions.json');
assert.equal(revision,json('docs/vroom/upstream.json').revision);

test('V reproduces the pinned Roam scores for ASCII file paths and basenames',()=>{
  assert.equal(labels.length,139);
  assert.equal(ranks.length,212);
  assert.equal(new Set(labels).size,labels.length);
  assert.equal(new Set(ranks.map(([q])=>q)).size,ranks.length);
  const covered=new Set();
  for (const [query,scores] of ranks) {
    assert.equal(scores.length,labels.length);
    for (const [i,label] of labels.entries()) {
      assert.equal(rank(query,label),scores[i],JSON.stringify({query,label}));
      covered.add(scores[i]);
    }
  }
  // Include absent, empty, every in-order score, substring, word starts,
  // prefix and exact. The pinned ranker supplies the individual expectations.
  assert.deepEqual([...covered].sort((a,b)=>a-b),[...Array(21).keys(),50,60,80,100]);
});

test('V matches file-only search and single-stage completion order at the 20-result limit',()=>{
  assert.deepEqual(completions.map(group=>group.paths.length),[64,0,1,19,20,21,64,64]);
  const sizes=new Set(), stages=new Set();
  let searches=0, steps=0;
  for (const {paths,cases} of completions) {
    const reversed=Object.freeze(paths.toReversed());
    Object.freeze(paths);
    for (const [query,picks] of cases) {
      const expected=picks.map(i=>paths[i]);
      const detail=JSON.stringify({query,files:paths.length});
      assert.ok(expected.every(path=>typeof path==='string'),detail);
      assert.deepEqual(complete(query,paths),expected,detail);
      // The machine may list the same saved files in any order. Even ties
      // at the cutoff must select exactly the same identities.
      assert.deepEqual(complete(query,reversed),expected,detail);
      sizes.add(expected.length);
      if (!query.includes('/')) { searches++; continue; }
      const folder=query.split('/')[0].toLowerCase();
      stages.add(folder);
      assert.ok(expected.every(path=>path.startsWith(folder+'/')),detail);
      steps++;
    }
  }
  assert.deepEqual([searches,steps],[263,238]);
  assert.deepEqual([...stages].sort(),['build','design','operate','plan','release','respond','retire','verify']);
  assert.deepEqual([...sizes].sort((a,b)=>a-b),[...Array(21).keys()]);
});
