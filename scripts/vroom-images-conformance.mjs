// Rebuild reference outcomes from Pi's exact durable sources and the
// lockfile-pinned Photon implementation. No model, HTTP access or npm hooks.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--check','--write'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':packages/durable';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',maxBuffer:8*1024*1024,env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('rev-parse','--verify',tree).trim(),'0cb8e4db10cdb14bf16307b4cd1d46a481e0f613');
const local=file=>readFileSync(new URL('../test/integration/'+file,import.meta.url));
const dep='node_modules/@silvia-odwyer/photon';
const pinned=JSON.parse(git('cat-file','blob',revision+':package-lock.json')).packages[dep];
const installed=JSON.parse(local('package-lock.json')).packages[dep];
assert.equal(installed.integrity,pinned.integrity);
assert.equal(installed.version,'0.3.3');
function checked(file,hash) {
  const contents=local(dep+'/'+file);
  assert.equal(createHash('sha256').update(contents).digest('hex'),hash);
  return contents;
}
const glue=checked('photon_rs.js','d51ba7a7ef9c23fbfec5423e01afd3fa9f6ad9c7ac4c20789aa9e4b3f9e0c157');
const wasm=checked('photon_rs_bg.wasm','06e9f6b245d53b488244e04dfe30e6731c029526101c6400e6490057fcfbdd04');
const {PhotonImage,initSync,flipv,fliph,resize,SamplingFilter}=await import('data:text/javascript;base64,'+glue.toString('base64'));
const deps={PhotonImage,initSync,flipv,fliph,resize,SamplingFilter,
  AgentDoc:{},ToolTask:{},defineExtension:spec=>spec,hook:(_,hooks)=>hooks};
function include(path,names) {
  let ts=git('cat-file','blob',tree+'/'+path+'.ts');
  if(path==='test/image-fixtures') ts=ts.slice(ts.indexOf('export type Rgb'));
  if(path==='src/errors') ts=ts.slice(0,ts.indexOf('\n}',ts.indexOf('function errorMessage'))+2);
  const body=stripTypeScriptTypes(ts,{mode:'strip'})
    .replace(/^import \{[^}]*\} from "[^"]+";/gm,'').replace(/^export /gm,'');
  assert.doesNotMatch(body,/\bimport\s*[(.'"]|^\s*(?:import|export)\b/m);
  const factory=new Function(...Object.keys(deps),'"use strict";\n'+body+'\nreturn {'+names+'};');
  Object.assign(deps,factory(...Object.values(deps)));
}
include('src/errors','errorMessage');
include('src/tools/image','detectSupportedImageMimeType');
include('src/tools/image-processor','imageLimits,toBase64,fromBase64,preparedNotes,INLINE_IMAGE_TYPES,base64Length');
include('src/images/encode','fittedSize,withinLimits,mayReturnAsIs,encodeToFit');
include('src/images/exif','exifOrientation');
include('src/images/index','createPhotonImages');
include('src/images/fit','fitImages,createFitImagesExtension');
include('test/image-fixtures','blocks,encode,encodeRgba,bmp,gif,noisyPng,withOrientation,decodedImage,tiff');
const processor=deps.createPhotonImages(wasm);
const hook=deps.createFitImagesExtension(processor).hooks[0].afterTool;
const defaults=deps.imageLimits();
const inputs={}, cases=[];
function source(name,mime,bytes) {
  inputs[name]={type:'image',mimeType:mime,data:typeof bytes==='string'?bytes:deps.toBase64(bytes)};
}
const jpeg=deps.encode(40,30,'jpeg');
const png=deps.encode(8,6,'png');
source('small','image/png',png);
source('jpeg','image/jpeg',jpeg);
source('wrong-type','image/png',jpeg);
source('wide','image/png',deps.encode(400,100,'png'));
source('thin','image/png',deps.encode(1,97,'png'));
source('round','image/png',deps.encode(4,3,'png'));
source('noise','image/png',deps.noisyPng(64,64));
source('bitmap','image/bmp',deps.bmp(4,4));
source('gif','image/gif',deps.gif());
source('gif87','image/gif',Buffer.concat([Buffer.from('GIF87a'),deps.gif().subarray(6)]));
// Lossless 4x2 red WebP. Construct both EXIF variants with Pi's TIFF helper.
const webp=Buffer.from('UklGRhwAAABXRUJQVlA4TA8AAAAvA0AAAAcQ9Y/+ByKi/wEA','base64');
source('webp','image/webp',webp);
const blue=Buffer.from('UklGRhwAAABXRUJQVlA4TA8AAAAvA0AAAAcQ0f/+ByKi/wEA','base64');
function riffChunk(tag,data) {
  const header=Buffer.alloc(8);
  header.write(tag);
  header.writeUInt32LE(data.length,4);
  return Buffer.concat([header,Buffer.from(data),Buffer.alloc(data.length%2)]);
}
const frame=file=>riffChunk('ANMF',Buffer.concat([
  Buffer.from([0,0,0,0,0,0,3,0,0,1,0,0,100,0,0,2]),file.subarray(12)
]));
const animation=riffChunk('RIFF',Buffer.concat([Buffer.from('WEBP'),
  riffChunk('VP8X',[2,0,0,0,3,0,0,1,0,0]),riffChunk('ANIM',[0,0,0,0,0,0]),
  frame(webp),frame(blue)]));
source('animated-webp','image/webp',animation);
const gif=Buffer.from(deps.gif());
const complete=Buffer.concat([gif.subarray(0,-4),Buffer.from([2,68,1,0,59])]);
source('complete-gif','image/gif',complete);
source('animated-gif','image/gif',Buffer.concat([complete.subarray(0,-1),complete.subarray(19)]));
for(const prefixed of [true,false]) {
  const bytes=Buffer.from([...(prefixed?[69,120,105,102,0,0]:[]),...deps.tiff(6,true)]);
  const data=Buffer.concat([webp.subarray(0,12),Buffer.from('VP8X'),
    Buffer.from([10,0,0,0,8,0,0,0,3,0,0,1,0,0]),webp.subarray(12),
    Buffer.from('EXIF'),Buffer.from([bytes.length,0,0,0]),bytes]);
  data.writeUInt32LE(data.length-8,4);
  source(prefixed?'webp-prefix':'webp-bare','image/webp',data);
}
source('damaged','image/png',png.subarray(0,40));
source('garbage','image/png',Buffer.from('not an image at all'));
source('malformed','image/png','%%%');
source('turned','image/jpeg',deps.withOrientation(jpeg,6));
const tile=deps.blocks([[[255,0,0],[0,255,0],[0,0,255]],[[255,255,0],[255,0,255],[0,255,255]]],16);
const grid=deps.encodeRgba(tile.rgba,tile.width,tile.height,'jpeg');
for(let i=1;i<=8;i++)
  source('exif-'+i,'image/jpeg',deps.withOrientation(grid,i,{little:i%2===0,app0:i%3===0}));

function projection(value,original,grid) {
  if(value.type==='text') return value.text;
  const {width,height,rgba}=deps.decodedImage(value.data);
  const colors=[];
  if(grid) for(let y=8;y<height;y+=16) for(let x=8;x<width;x+=16) {
    const at=(y*width+x)*4;
    colors.push(4*(rgba[at]>127)+2*(rgba[at+1]>127)+(rgba[at+2]>127));
  }
  return {width,height,mimeType:value.mimeType,unchanged:value.data===original.data,colors};
}
async function exercise(name,ids,resize={}) {
  const limits={...defaults,...resize};
  const output=[{type:'text',text:'before'}];
  for (const id of ids) output.push(inputs[id],{type:'text',text:'after '+id});
  const model={inputLimits:{images:{resize}}};
  const api={snapshot:async()=>({model:{provider:'local',modelId:'vision'}}),
    models:{getModel:()=>model}};
  const request={output,diagnostics:[{severity:'info',code:'test',message:'prior'}]};
  const fitted=await deps.fitImages(output,limits,processor);
  const result=await hook({},request,api,{});
  assert.equal(await hook({parent:1},request,api,{}),undefined);
  assert.equal(result===undefined,fitted.kind==='unchanged');
  const blocks=fitted.content??output;
  const notes=fitted.notes??[];
  if(result) {
    assert.deepEqual(result.output,blocks);
    assert.deepEqual(result.diagnostics[0],request.diagnostics[0]);
    assert.equal(result.diagnostics.length,notes.length?2:1);
    if(notes.length) assert.deepEqual(result.diagnostics[1],{severity:'info',code:'image',message:notes.join(' ')});
  }
  const shown=blocks.map((b,i)=>{
    if(b.type==='image') assert.ok(b.data.length<=limits.maxBytes);
    const id=ids.find(id=>b.data===inputs[id].data);
    return projection(b,id?inputs[id]:{},name.startsWith('exif-'));
  });
  cases.push({name,ids,limits,changed:fitted.kind==='fitted',shown,notes});
}
await exercise('text',[]);
for(const id of Object.keys(inputs)) await exercise(id,[id]);
await exercise('first webp frame',['animated-webp'],{maxWidth:2});
await exercise('half width',['wide'],{maxWidth:200});
await exercise('half height',['wide'],{maxHeight:50});
await exercise('round half up',['round'],{maxWidth:2});
await exercise('keep one pixel',['thin'],{maxHeight:7});
await exercise('after rotation',['turned'],{maxHeight:20});
await exercise('byte pressure',['noise'],{maxBytes:8000});
await exercise('impossible',['small'],{maxBytes:4});
await exercise('mixed',['bitmap','damaged','wide','small'],{maxWidth:200});
// Workers call prepare directly with the declared MIME type. The
// fitImages hook instead supplies the detected type. Exercise both.
const prepared=[];
for(const {name,ids,limits} of cases){
  if(ids.length!==1) continue;
  const id=ids[0], input=inputs[id];
  let raw;
  try {raw=deps.fromBase64(input.data);}catch{continue;}
  const outcome=await processor.prepare(raw,input.mimeType,limits);
  const result=outcome===undefined?null:{
    mimeType:outcome.mimeType,unchanged:outcome.data===input.data,
    ...(outcome.resized?{resized:outcome.resized}:{}),
    ...(outcome.convertedFrom?{convertedFrom:outcome.convertedFrom}:{})
  };
  prepared.push({id,name,limits,result});
}
const workerFile=new URL('../hashish/internal/roomimages/testdata/pi-processor.json',import.meta.url);
const workerBytes=JSON.stringify({revision,photon:installed.version,prepared},null,2)+'\n';
if(mode==='--write') writeFileSync(workerFile,workerBytes);
else assert.equal(readFileSync(workerFile,'utf8'),workerBytes);
console.log('Direct image preparation',prepared.length,'calls,',prepared.filter(x=>x.result===null).length,'omitted');
const target=new URL('../hashish/internal/roomimages/testdata/pi-images.json',import.meta.url);
const serialized=JSON.stringify({revision,photon:installed.version,inputs,cases},null,2)+'\n';
if(mode==='--write') writeFileSync(target,serialized);
else assert.equal(readFileSync(target,'utf8'),serialized);
console.log('Pinned Pi and Photon',installed.version,Object.keys(inputs).length,'inputs',cases.length,'mixed-content cases and',cases.length*2,'tool calls');
