import assert from 'node:assert/strict';

// Import the original top-level functions, including private helpers. Keep
// their decisions intact. The host, schemas and live document log are not
// needed to compare one caller operating on an exact, unchanging snapshot.
export function declarations(file, names) {
  return names.map(name=>{
    const start = file.search(new RegExp('^(?:export )?function '+name+'\\(', 'm'));
    const end = file.indexOf('\n}',start);
    assert.ok(start>=0 && end>start,'Missing Pi declaration '+name);
    return file.slice(start,end+2);
  }).join('\n');
}
export function constant(file, name) {
  const line = file.match(new RegExp('^(?:export )?const '+name+'(?:: [\\w]+)? = .+;', 'm'));
  assert.ok(line,'Missing Pi constant '+name);
  return line[0];
}
// Adapter for immutable string positions. With one writer, an immediate
// delete and insert can use numeric offsets as IDs. Deleting the selection
// preserves the offset of its left neighbor. Replay of the mutations below
// uses the same order. This does not test CRDT identity, concurrency,
// CodeMirror, live anchors across edits or authenticated session delivery.
export const adapter = `
const messages={message:key=>key};
const invalid=(_kind,detail,fields)=>Object.assign(new Error(detail),{refusal:fields?.message});
export function snapshot(value) {
  return {
    text:{length:value.length, toString:()=>value, sliceString:(a,b)=>value.slice(a,b)},
    ids:{
      at:counter=>({bunchId:'snapshot',counter}),
      isKnown:id=>id.bunchId==='snapshot' && id.counter>=0 && id.counter<value.length,
      indexOf:id=>id.counter,
    },
  };
}
export function applyMutation(state,mutation) {
  const value=state.text.toString();
  if(mutation[0]===4) {
    const start=mutation[2], end=mutation[4]+1;
    if(start<0 || end>value.length || end-start!==mutation[5])throw Error('Unexpected deletion');
    return {state:snapshot(value.slice(0,start)+value.slice(end))};
  }
  if(mutation[0]!==2)throw Error('Unexpected mutation type');
  const start=mutation[1]===null?0:mutation[2]+1;
  return {state:snapshot(value.slice(0,start)+mutation[5]+value.slice(start))};
}
`;
