// Use explicit top-level heading tokens for the section/outline tests.
// The Marked package is not needed by this comparison.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
const api=evaluate(source('plugins/docs/doc-text.ts'),{
  invalid:(_key,message)=>Error(message),DOCS_READ:'docs_read'
},'{headOf,sectionOf,outlineOf,partOf,partsOf,SUMMARY_CHARS}');
const heads=[],tests=[],parts=[],cases=[];
const headOf=(text,fallback)=>{
  const result=api.headOf(text,fallback);
  heads.push({text,fallback,...result});
  return result;
};
const suite=source('plugins/docs/test/doc-text.test.ts');
evaluate(suite.slice(suite.indexOf('describe("a head"'),suite.indexOf('describe("headings"')),
  {assert,headOf,describe:(_,f)=>f(),it:(name,f)=>{f();tests.push(name)},SUMMARY_CHARS:api.SUMMARY_CHARS});
for(const head of ['   # Intro ###\r\nsum\rtext\n> quote\n','# no title?\n1. item','### more','\n  # 🪴\n\nCafé\n|r|','\n    # code','##\nraw'])headOf(head,'guide');
for(const [chunk,n,suffix] of [['',1,''],['b',30000,''],['a',29999,'💡!'],['e',30000,'💡'],['🚀',50000,'z'],
  ['résumé\r\n',8000,'end'],['x\n',1000,'z'.repeat(1)],['x',100001,'']]){
  const text=chunk.repeat(n)+suffix;
  const out=Array.from({length:api.partsOf(text)},(_,i)=>api.partOf(text,i+1).text);
  assert.equal(out.join(''),text);assert.throws(()=>api.partOf(text,out.length+1));
  parts.push({chunk,n,suffix,lengths:out.map(s=>s.length)});
}
for(const whole of [false,true])for(const intro of ['','scope\r\n']){
  let text=intro;
  const headings=[];
  for(const [level,title] of [[1,'Start'],[2,'Design'],[3,'Note'],[3,'Note'],[2,'Build 🪴'],[3,'Tools']]){
    headings.push({key:'h'+(headings.length+1),level,title,at:text.length});
    text+='#'.repeat(level)+' '+title+'\r\nbody 💡\n';
  }
  const tree={text,headings};
  const outline=api.outlineOf('demo','Start',tree,whole,1);
  const selections=['h0','h1','h2','h3','h4','h5','h6','h7','Start','Design','Note','Build 🪴','missing'].map(name=>{
    try{
      const span=api.sectionOf(tree,name,whole);
      return {name,key:span.key,value:text.slice(span.start,span.end)};
    }catch{return {name,key:'',value:''}}
  });
  cases.push({text,whole,headings,outline:outline.headings,selections});
}
save('internal/roomplugins/testdata/pi-doc-reader.json',{heads,tests,parts,cases});
console.log(tests.length,'Pi head tests,',heads.length,'titles,',parts.length,'lossless splits,',cases.length,'outlines,',cases.flatMap(c=>c.selections).length,'section reads');
