// Pinned Transcript callbacks. MIT, docs/vroom/PI-LICENSE.
// Substitute the page host and the single authorized session. Each marks
// call crosses a process boundary and reopens the real private V store.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {evaluate,source} from './lib-pinned-roam.mjs';
import {replay} from '../test/integration/transcript-reading-fixture.mjs';

const root=mkdtempSync(join(tmpdir(),'vroom-reading-'));
const room='112a3936-3521-4f12-95e1-3f1d72007169';
const exe=process.env.VROOM_READ_MARKS||join(root,process.platform==='win32'?'marks.exe':'marks');
const path=name=>source('plugins/transcript/'+name);
const contract={name:'MyMarks'},readAt={name:'ReadAt'};
const id=x=>x,ids={session:id,epochMs:id};
class ChordError extends Error {
  constructor({code,message,key}){super(message);this.code=code;this.key=key;}
}
const isChordError=(failure,code)=>failure instanceof ChordError&&failure.code===code;
const markRead=evaluate(path('mark-read.ts'),{ReadAt:readAt,isChordError,messageOf:id},'markRead');
const tests=[];
let before,after,requests=0;
const context={};
function store(viewer,session,value){
  requests++;
  return execFileSync(exe,[root,viewer,session,String(value)],{encoding:'utf8',timeout:15000}).trim();
}
function set(viewer,entry){
  const {workspace,row,mark,value}=entry;
  assert.equal(workspace,row);
  assert.equal(mark,readAt.name);
  const receipt=store(viewer,workspace,value);
  if(receipt==='forbidden'||receipt==='invalid')throw new ChordError({code:receipt});
  if(Number(receipt)>value)throw new ChordError({code:'invalid',key:'markBelow'});
  assert.equal(Number(receipt),value);
}
function sessionsServer(){
  return {
    session:()=>room,close:()=>{},n:{
      pi:'pi',person:()=>({person:'leo'}),
      things:{makeWorkspace:()=> 'team',setMark:entry=>set(entry.person,entry)},
      host:{root:(run,ctx,{principal})=>run({get:async kind=>{
        assert.equal(kind,contract);
        return {set:async entry=>set(principal.person,entry)};
      }})},
      world:{rows:table=>{
        assert.equal(table,'marks');
        return [{person:'leo',mark:readAt.name,value:store('leo',room,'get')}];
      }},
    },
  };
}
try{
  if(!process.env.VROOM_READ_MARKS)execFileSync(process.env.VEXE||resolve('.tools/v/v'),
    ['-cc','gcc','-cflags','-pipe','-o',exe,'test/integration/read_marks'],{timeout:300000,stdio:'inherit'});
  evaluate(path('test/mark-read.test.ts'),{
    assert,context,ids,ChordError,isChordError,ReadAt:readAt,MyMarks:contract,Place:{name:'Place'},BY:'fixture',
    markRead,sessionsServer,beforeEach:fn=>{before=fn;},afterEach:fn=>{after=fn;},
    describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn}),
  });
  assert.equal(tests.length,2);
  // Isolate callbacks while still reopening the store on every operation.
  for(const {fn} of tests){
    try{await before();await fn();}finally{await after();}
    assert.equal(store('anna',room,'get'),'0');
    rmSync(join(root,'.hashstack'),{recursive:true,force:true});
  }
  for(const code of ['invalid','forbidden'])await assert.rejects(
    markRead({set:async()=>{throw new ChordError({code,key:'anotherFailure'});}},room,1500,context),
    e=>isChordError(e,code));
  const browser=await replay(path,at=>store('anna',room,at));
  assert.equal(store('anna',room,'get'),'42');
  assert.equal(store('leo',room,'get'),'0');
  console.log(JSON.stringify({nativeCallbacks:tests.map(t=>t.name),requests,...browser}));
}finally{rmSync(root,{recursive:true,force:true});}
