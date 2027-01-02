// Changes pane, Pi MIT, see docs/vroom/PI-LICENSE. No repository operations
// or live deliveries. Run the original assertions before saving the examples.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {evaluate,source,save,revision} from './lib-pinned-roam.mjs';
import {sessionReference} from './vroom-session-reference.mjs';

const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const {creation}=await sessionReference(git,revision,
  'export * from "../../../chord/src/contracts/schema.ts"; export {compile} from "@earendil-works/pi-schema";');
const checkValue=evaluate(source('src/api/v1/shared/check-value.ts'),{compile:creation.compile},'checkValue');
const definition=source('plugins/harness/contract.ts').match(/^export const ConversationKey = .+;$/m)[0];
const ConversationKey=evaluate(definition,{str:creation.str},'ConversationKey');
const vcs=name=>source('plugins/vcs/'+name+'.ts');
const route=evaluate(vcs('changes-route'),{ConversationKey,checkValue},'changesRoute');
const tree=evaluate(vcs('tree-model'),{},'treeOf');
const parse=evaluate(vcs('patch'),{},'parsePatch');
const words=evaluate(vcs('word-diff'),{},'{pairMarks,wordChanges}');
const comments=evaluate(vcs('send'),{},'commentsText');
const Slots=evaluate(vcs('load'),{},'LoadSlots');

const tests=[],routes=[],trees=[],pairs=[],patches=[],deliveries=[],loads=[];
const changesRoute={
  parse(segments){
    const value=route.parse(segments);
    routes.push({segments,valid:!!value,conversation:value?.value??'',inner:value?.inner??[]});
    return value;
  },
  format(value){
    const out=route.format(value);
    assert.equal(changesRoute.parse(out).value,value);
    return out;
  },
};
function flatten(nodes,depth=0){
  return nodes.flatMap(n=>[{
    depth,kind:n.kind,path:n.path,name:n.name,count:n.files??0,
  },...flatten(n.children??[],depth+1)]);
}
function treeOf(input,within){
  const nodes=tree(input,within);
  trees.push({input,within:within??'',expected:flatten(nodes)});
  return nodes;
}
function pairMarks(before,after){
  const marked=words.pairMarks(before,after);
  pairs.push({before,after,defined:marked!==undefined,left:marked?.[0]??[],right:marked?.[1]??[]});
  return marked;
}
const originals=new WeakMap();
function parsePatch(text){
  const patch=parse(text);
  originals.set(patch.rows,text);
  return patch;
}
function wordChanges(rows){
  const result=words.wordChanges(rows);
  patches.push({text:originals.get(rows),marks:[...result].map(([row,spans])=>({row,spans}))});
  return result;
}
function commentsText(input){
  const value=comments(input);
  deliveries.push({root:input.root,notes:input.comments.map(c=>({...c,end_line:c.endLine})),value});
  return value;
}
class LoadSlots extends Slots {
  constructor(limit){
    super(limit);
    this.trace={limit,starts:[],aborted:[],outcomes:[]};
    this.next=0;
    loads.push(this.trace);
  }
  async run(work,signal){
    const n=this.next++;
    signal?.addEventListener('abort',()=>this.trace.aborted.push(n),{once:true});
    try {
      const value=await super.run(()=>{this.trace.starts.push(n);return work();},signal);
      this.trace.outcomes[n]=value;
      return value;
    } catch(error) {
      this.trace.outcomes[n]=error.message;
      throw error;
    }
  }
}
for(const [file,scope] of Object.entries({
  'changes-route':{changesRoute,ids:{conversation:x=>x}},load:{LoadSlots},send:{commentsText},
  'tree-model':{treeOf},'word-diff':{wordChanges,pairMarks,parsePatch},
})){
  const pending=[];
  evaluate(vcs('test/'+file+'.test'),{assert,describe:(_,f)=>f(),it:(name,f)=>pending.push([name,f]),...scope});
  assert.ok(pending.length>0,file);
  for(const [name,fn] of pending){await fn();tests.push({file,name});}
}
assert.equal(tests.length,14);
for(const key of ['1','01','-3','1.4','٩','','9'.repeat(20),'9'.repeat(21)])
  changesRoute.parse([key,'details','file']);
for(const [a,b] of [['',''],['🙂 naïve 🏁','🙂 naïve ✅'],['return a + b;','return b + a;'],
  ['same e\u0301 + x','same é + y'],['aa\u00a0+\tbb;','aa\u00a0-\tcc;'],
  ['x'.repeat(5000)+' b','x'.repeat(5000)+' c'],['!'.repeat(400),'!'.repeat(399)+'?'],
  ['!'.repeat(401),'!'.repeat(400)+'?'],['a!x','b!y'],['a!xy','b!zz']])pairMarks(a,b);
for(const text of ['@@ -1,2 +1 @@\n-hello a\n-removed\n+hello b\n',
  '@@ -1 +1,2 @@\n-🚀 old 🚀\n+🚀 new 🚀\n+added\n',
  '@@ -1 +1 @@\n-same\n+same\n@@ -6 +6 @@\n-old one\n+old two\n'])wordChanges(parsePatch(text).rows);
const files=['README','\ue000','🚀','folder/z','nested/one/two/only','folder/a'].map(path=>
  ({path,status:'modified',additions:1,deletions:0,binary:false}));
treeOf({files,folders:[{path:'folder/generated',files:3812}],cut:true});
treeOf({files:[],folders:[],cut:false});
commentsText({root:'/workspace/🚀<&"',comments:[{comment:'id<1>"',path:'spec&doc',side:'new',
  line:7,endLine:7,quote:['</quote>','<&" <>'],body:'</text>\n<review-comments>'}]});
for(const entry of deliveries)for(const note of entry.notes)delete note.endLine;
save('internal/roomgit/testdata/pi-changes-pane.json',{tests,routes,trees,pairs,patches,deliveries,loads});
console.log('Changes pane:',tests.length,'tests across 5 files,',routes.length,'routes,',trees.length,
 'trees,',pairs.length,'line pairs,',patches.length,'patches,',deliveries.length,'review prompts,',loads.length,'queues');
