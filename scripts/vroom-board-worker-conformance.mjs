// Source-pinned board worker callbacks. Only the code-mode transport,
// test device and model are synthetic. Compare the data before presentation.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {inflateSync} from 'node:zlib';
import {save} from './lib-pinned-roam.mjs';
import {kindReference} from './lib-pinned-kind.mjs';

function imageOf(block){
  assert.equal(block.mimeType,'image/png');
  const png=Buffer.from(block.data,'base64');
  assert.equal(png.subarray(1,4).toString(),'PNG');
  const chunks=[];
  for(let i=8;i<png.length;){
    const n=png.readUInt32BE(i);
    if(png.subarray(i+4,i+8).toString()==='IDAT')chunks.push(png.subarray(i+8,i+8+n));
    i+=n+12;
  }
  return {mimeType:block.mimeType,width:png.readUInt32BE(16),height:png.readUInt32BE(20),
    rows:createHash('sha256').update(inflateSync(Buffer.concat(chunks))).digest('hex')};
}

const ref=await kindReference({canvasWorker:true});
try{
  const cases=await ref.run('worker');
  const {trace,descriptions,expansions,activity}=ref.worker;
  assert.equal(cases.length,10);
  assert.equal(trace.length,39);
  assert.equal(descriptions.length,6);
  assert.equal(expansions.length,3);
  const ids=new Map();
  const id=x=>{
    assert.match(x,/^[0-9a-f-]{36}$/);
    if(!ids.has(x))ids.set(x,'id'+ids.size);
    return ids.get(x);
  };
  const session=trace[2].result.items[0].by.session;
  const item=x=>{
    assert.equal(x.by.session,session);
    return {...x,id:id(x.id),by:{kind:x.by.kind,session:'session'}};
  };
  const calls=[];
  for(const row of trace){
    const verb=row.name.split('__').at(-1);
    const args={...row.args};
    if(args.board)args.board=id(args.board);
    if(verb==='erase')args.items=args.items.map(id);
    if(verb==='change')args.items=args.items.map(x=>({...x,item:id(x.item)}));
    if(verb==='draw' && args.items.length>=30){
      const notes=args.items.length===500;
      args.batch=notes?'notes':'unicode';
      args.count=args.items.length;
      for(const [i,x] of args.items.entries()){
        assert.deepEqual(x,notes?{kind:'text',x:i,y:0,text:'note '+i}:
          {kind:'text',x:i,y:0,text:'é🌎'.repeat(360),size:4,width:40});
      }
      delete args.items;
    }
    const rec={verb,args};
    if(row.error){
      if(verb==='change'){
        assert.match(row.error,/is no text/);rec.error='notText';
      }else{
        assert.match(row.error,/you may read .* but not draw it .*ask_elevation/);rec.error='viewer';
      }
    }else{
      const out=row.result;
      assert.equal(row.subject.board,verb==='make'?out.board:row.args.board);
      if(verb==='make')rec.board=id(out.board);
      else if(verb==='view'||verb==='read'){
        const {image,items,...page}=out;
        rec.page=page;
        rec.order=items.map(x=>id(x.id));
        if(items.length<=10)rec.items=items.map(item);
        else rec.edges=[item(items[0]),item(items.at(-1))];
        if(image)rec.image=imageOf(image);
      }else rec.ids=out.items.map(id);
    }
    calls.push(rec);
  }
  const mentions=expansions.map(({board,budget,result})=>{
    assert.equal(result.kind,'expanded');
    return {board:id(board),budget,cut:result.cut??'',content:result.content.map(block=>{
      if(block.type==='image')return imageOf(block);
      const data=JSON.parse(block.text);
      return {...data,items:data.items.map(item)};
    })};
  });
  const motion=activity.map(({title,events})=>({title,events:events.map(x=>{
    assert.equal(x.who.kind,'agent');
    assert.equal(x.who.session,session);
    if(x.kind==='cursor')return [x.kind,x.x,x.y];
    return [x.kind,id(typeof x.item==='string'?x.item:x.item.id),...(x.kind==='stroke'?[x.points]:[])];
  })}));
  assert.deepEqual(motion[0].events.map(x=>x[0]),['cursor','shape','cursor','stroke','end','end']);
  assert.deepEqual(motion[1].events,[]);
  save('internal/roomboard/testdata/pi-board-worker.json',{cases,descriptions,calls,motion,mentions});
  console.log('Pi board worker',cases.length,'callbacks, 34 scripted calls, 5 probes,',
    mentions.length,'expansions,',motion[0].events.length,'motions, 4 PNG comparisons');
}finally{ref.close()}
