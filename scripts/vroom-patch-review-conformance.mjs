import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
const vcs=name=>source('plugins/vcs/'+name+'.ts');
const {parsePatch}=evaluate(vcs('patch'),{},'{parsePatch}');
const {threadsOf,placeThreads}=evaluate(vcs('anchors'),{},'{threadsOf,placeThreads}');
const tests=[],patches=[],placements=[];
const runner={assert,describe:(_,f)=>f(),it:(name,f)=>{f();tests.push(name)},epochOf:x=>x};
function parse(text){
  const result=parsePatch(text);
  const rows=result.rows.map(r=>[r.kind,r.change??'',r.old??-1,r.new??-1,r.oldIndex??-1,r.newIndex??-1,
    r.oldStart??0,r.newStart??0,Number(r.noNewline??false),r.section??r.text].join('|'));
  const notes=result.notes.map(n=>[n.kind,n.from??'',n.to??'',n.mode??''].join('|'));
  if(!patches.some(p=>p.text===text))patches.push({text,notes,rows,before:result.old,after:result.new});
  return result;
}
evaluate(vcs('test/patch.test'),{...runner,parsePatch:parse});
const {PATCH,comment}=evaluate(vcs('test/anchors.test'),{...runner,parsePatch:parse,threadsOf,placeThreads},'{PATCH,comment}');
for(const text of ['diff --git a/test b/test\ncopy from a\ncopy to b\n@@ -12 +9 @@ start\n-x\n+y\n',
  'deleted file mode 100644\n@@ -1,1 +0,0 @@\n-gone\n','GIT binary patch\n',
  '@@ -5,2 +9,3 @@\n a\n-b\n+c\n+d\ndiff --git a/other b/other\n@@ -2 +3 @@\n no\n'])parse(text);
const file=patches.find(p=>p.text.includes('beta two')).text;
for(const side of ['old','new'])for(const line of [1,2,3,4,40])for(const quote of [
  [],['alpha'],['beta'],['beta two','gamma'],['delta','epsilon'],['missing']
]){
  const comments=[comment('a',line,line,quote,'',side),comment('b',1,1,['alpha']),comment('c',0,0,[],'a'),
    comment('d',0,0,[],'b'),comment('e',0,0,[],'a')];
  const threads=threadsOf(comments);
  const placed=placeThreads(PATCH.rows,threads);
  const positions=threads.map(t=>[...placed.at].find(([,list])=>list.includes(t))?.[0]??-1);
  const replies=threads.map(t=>t.replies.map(x=>x.comment));
  placements.push({side,line,quote,positions,replies});
}
save('internal/roomgit/testdata/pi-patch-review.json',{tests,patches,file,placements});
console.log(tests.length,'Pi patch and anchor tests,',patches.length,'patches,',placements.length,'comment placements');
