// Pi's own canvas assertions plus focused boundary inputs. No DOM or
// network. IDs, clocks and the mapping of synthetic callers are local.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {storeReference} from './vroom-store-reference.mjs';

const src=name=>source('plugins/canvas/'+name+'.ts');
function section(name,start,end){
  const s=src(name),i=s.indexOf(start),j=end?s.indexOf(end,i):s.length;
  assert.ok(i>=0 && j>i,name+' section');
  return s.slice(i,j);
}
const chord=await storeReference(process.argv[2],{board:true});
const checkValue=evaluate(source('src/api/v1/shared/check-value.ts'),{compile:chord.compile},'checkValue');
const {Rect,REACH}=evaluate(section('contract','export const ITEMS_MAX','const SKETCHES ='),
  {...chord,Caller:chord.str()},'{Rect,REACH}');
const font=evaluate(src('stroke-font'),{},'{GLYPHS,glyphOf,EM,LINE,BASELINE}');
assert.equal(font.GLYPHS.length,95);
const byBase={};
for(let i=128;i<=0x10ffff;i++){
  const ch=String.fromCodePoint(i),base=ch.normalize('NFD').charAt(0);
  if(base>=' ' && base<='~')byBase[base]=(byBase[base]??'')+ch;
}
// Hershey's original data and attribution are described in font.v.
save('internal/roomboard/font.json',{raw:font.GLYPHS,byBase});
let next=0,now=1000;
const Date={now:()=>now};
const draw=evaluate(section('drawn','const TEXT_SIZE =','export const ShownItem =')+
  section('drawn','export function shownOf'),{...font,uuidv7:()=>'shape-'+ ++next},'{newItemOf,shownOf}');
const cards=evaluate(src('tool-calls'),{},'{countOf,madeOf}');
const {corners,touches}=evaluate(src('geometry'),{},'{corners,touches}');
const regionOf=evaluate(section('raster','const EMPTY_REGION','export function render'),{REACH,corners},'regionOf');
const undo=evaluate(section('undo','export const NO_STACKS'),{UNDO_MAX:100,UNDO_BYTES_MAX:524288},
  '{asApplied,withDone,NO_STACKS,UNDO_BYTES_MAX}');
const callerKeyOf=who=>JSON.stringify(who);
const heard=evaluate(section('live','export function heardWith'),{Date},'heardWith');
const budget=evaluate(section('motion','export const MOTION_PER_SECOND'),{Date,callerKeyOf},'motionBudget()');
const cases=[],items=[],glyphs={},tools=[],motion=[],edge=[],rates=[];
function newItemOf(input){
  const output=draw.newItemOf(input);
  items.push({input,output,shown:draw.shownOf({...output,z:0,author:{kind:'server'}})});
  return output;
}
function glyphOf(ch){
  const glyph=font.glyphOf(ch);
  glyphs[ch]=JSON.stringify([glyph.advance,glyph.strokes]);
  return glyph;
}
function card(fn){
  return input=>{
    const answer=cards[fn](input);
    tools.push({fn,input,answer:answer??null});
    return answer;
  };
}
function heardWith(before,key,{who,...event}){
  const result=heard(before,key,{who,...event}),state=result.get(key);
  motion.push({reset:!before.size,event,cursor:state.cursor,
    shapes:Object.fromEntries(state.shapes),strokes:Object.fromEntries(state.strokes)});
  return result;
}
const hooks={
  assert,REACH,Rect,checkValue:(s,v)=>assert.equal(checkValue(s,v),undefined),callerKeyOf,
  ...draw,newItemOf,glyphOf,countOf:card('countOf'),madeOf:card('madeOf'),heardWith,
  ...undo,asApplied:(e,ids)=>{
    const result=undo.asApplied(e,ids);
    edge.push({op:'applied',kind:e.kind,asked:(e.items??e.before).map(x=>x.id??x.item),ids,
      keep:(result?.items??result?.before??[]).map(x=>x.id??x.item)});
    return result;
  },withDone:(s,e)=>{
    const result=undo.withDone(s,e);
    edge.push({op:'stack',kind:e.kind,count:e.items.length,coords:e.items[0].body.points?.length??0,
      kept:result.done.length,first:result.done[0].items[0].id});
    return result;
  },touches:(item,p,t)=>{
    const hit=touches(item,p,t);
    edge.push({op:'hit',item,p,t,hit});
    return hit;
  },regionOf:rows=>{
    const rect=regionOf(rows);
    edge.push({op:'region',rows,rect});
    return rect;
  }
};
for(const suite of ['drawn','stroke-font','tool-calls','live','robustness']){
  evaluate(src('test/'+suite+'.test'),{...hooks,describe:(_,f)=>f(),it:(name,f)=>{
    assert.equal(f(),undefined);
    cases.push({suite,name});
  }});
}
assert.equal(cases.length,13);
for(const input of [
  {kind:'line',x1:4.48,y1:-10.25,x2:4.48,y2:-24,arrow:'both',stroke:'thick'},
  {kind:'ellipse',x:5,y:7,w:12.31,h:44.91,rotation:-0.75654,fill:'tint',color:'violet'},
  {kind:'pencil',points:[-10,10,20,24,0,17,-10,10],stroke:'thin'},
  {kind:'text',text:'Café 😀\n  two words',x:-15.25,y:0,size:17.5,width:50},
  {kind:'text',text:'Åîâ 🚗\nÉ',x:0,y:0}
])newItemOf(input);
hooks.regionOf([]);
hooks.regionOf(items.map(x=>x.output));
for(const [ms,user,kind,n] of [[1000,'a','cursor',60],[1750,'a','stroke',1],[1760,'b','shape',1],
  [1770,'a','end',1],[1800,'a','cancel',1],[1950,'a','cursor',1],[2000,'a','cursor',1]]){
  now=ms;
  const sent=Array.from({length:n},()=>budget({kind,who:{kind:'person',person:user}})).filter(Boolean).length;
  rates.push({ms,user,kind,n,sent});
}
save('internal/roomboard/testdata/pi-board-drawing.json',{cases,items,glyphs,tools,motion,edge,rates});
console.log('Pi canvas',cases.length,'callbacks,',items.length,'items,',Object.keys(glyphs).length,'glyphs,',
  tools.length,'cards,',motion.length,'live changes,',edge.length,'edge checks,',rates.reduce((n,x)=>n+x.n,0),'motion attempts');
