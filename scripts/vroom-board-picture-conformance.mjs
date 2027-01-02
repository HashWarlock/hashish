// Pinned Pi image tests run with the original decoder, geometry, drawing
// and PNG functions. Compare decoded RGB, independent of zlib bitstream.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {crc32,deflateSync,inflateSync} from 'node:zlib';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const plugin=name=>source('plugins/canvas/'+name+'.ts');
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const geometry=evaluate(plugin('geometry'),{},'{corners,meets}');
const font=evaluate(plugin('stroke-font'),{},'{EM,LINE,glyphOf}');
const ref=evaluate(plugin('raster'),{...geometry,...font,REACH:1000000},'{render,frameOf,regionOf,PICTURE_SIDE_MAX}');
const encode=evaluate(plugin('png'),{crc32,deflateSync},'png');
const cases=[],frames=[],regions=[],images=[],pngs=[];
function render(items,frame){
  const out=ref.render(items,frame);
  const repeat=items.length>1 && items.every(x=>JSON.stringify(x)===JSON.stringify(items[0]));
  images.push({items:repeat?[items[0]]:items,repeat:repeat?items.length:1,frame,
    width:out.width,height:out.height,left:out.left,rgb:hash(out.pixels)});
  return out;
}
function png(input){
  const bytes=encode(input);
  const n=new DataView(bytes.buffer).getUint32(33);
  pngs.push({...input,pixels:[...input.pixels],header:[...bytes.subarray(0,33)],rows:[...inflateSync(bytes.subarray(41,41+n))]});
  return bytes;
}
for(const suite of ['raster','png']){
  evaluate(plugin('test/'+suite+'.test'),{...ref,assert,inflateSync,png,render,
    frameOf:r=>{const f=ref.frameOf(r);frames.push(f);return f},
    regionOf:items=>{const r=ref.regionOf(items);regions.push({items,r});return r},
    describe:(_,fn)=>fn(),it:(name,fn)=>{assert.equal(fn(),undefined);cases.push({suite,name})}});
}
assert.equal(cases.length,8);
const drawn=plugin('drawn');
let i=0;
const newItem=evaluate(drawn.slice(drawn.indexOf('const TEXT_SIZE ='),drawn.indexOf('export const ShownItem ='))+
  drawn.slice(drawn.indexOf('export function shownOf')),{...font,uuidv7:()=>'shape-'+ ++i},'newItemOf');
const mixed=[
  {kind:'rect',x:10,y:20,w:100,h:58,fill:'tint',color:'orange'},
  {kind:'ellipse',x:195,y:25,w:105,h:55,fill:'solid',color:'blue'},
  {kind:'text',text:'API',x:35,y:33,size:30},
  {kind:'line',x1:110,y1:48,x2:195,y2:48,arrow:'both',color:'red'},
  {kind:'pencil',points:[20,90,136,110,270,95],color:'green',stroke:'thin'},
  {kind:'text',text:'Café    42\none two three',width:90,x:36,y:130,size:18,rotation:-0.125,color:'violet'},
].map(newItem);
render(mixed,ref.frameOf(ref.regionOf(mixed)));
save('internal/roomboard/testdata/pi-board-picture.json',{cases,frames,regions,images,pngs});
console.log('Pi canvas',cases.length,'callbacks,',images.length,'RGB comparisons,',
  images.reduce((n,r)=>n+r.width*r.height,0),'pixels,',pngs.length,'PNG round trip');
