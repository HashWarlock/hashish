import {source,evaluate,save} from './lib-pinned-roam.mjs';

const api=evaluate(source('plugins/canvas/camera.ts'),{
  obj:()=>1,num:()=>1,nullable:()=>1,canvasWeb:{pageSlot:()=>1}
},'{boardPoint,zoomedAt,panned,fitted}');
const geom=evaluate(source('plugins/canvas/geometry.ts'),{},'{meets,corners,boundsOf,placer,unrotated,touches}');
const views=[],drawings=[];
for(const region of [{x:0,y:0,w:0,h:0},{x:-31,y:15,w:1440,h:800},{x:1,y:-1,w:20000,h:100}]){
  for(const [width,height] of [[390,844],[1600,900],[1024,768]]){
    const initial=api.fitted(region,width,height);
    let camera=initial;
    const moves=[];
    for(const factor of [0.05,2,8,1.15,13,0.7,0.001,1,10]){
      const point=[width*factor/8,height*0.62],dx=factor*-5,dy=7.5;
      const board=api.boardPoint(camera,point);
      const zoom=api.zoomedAt(camera,factor,point);
      camera=api.panned(zoom,dx,dy);
      moves.push({factor,point,dx,dy,board,zoom,after:camera});
    }
    views.push({region,width,height,initial,moves});
  }
}
const shapes=[
  {kind:'rect'},{kind:'ellipse'},{kind:'text'},
  {kind:'line',x1:1,y1:0,x2:0,y2:1},{kind:'pencil',points:[0,0,0.5,0.8,1,0]},
  {kind:'pencil',points:[0.5,0.5]},{kind:'pencil',points:[]}
];
const regions=[{x:-80,y:-40,w:30,h:30},{x:0,y:0,w:500,h:50},{x:900,y:900,w:20,h:20}];
for(const body of shapes)for(const rotation of [0,0.45,-1.2,Math.PI/2])for(const filled of [false,true]){
  const item={x:-55,y:5,w:150,h:27,rotation,body,style:{fill:filled?'red':'none'}};
  const place=geom.placer(item);
  const points=[[-30,-10],[0.5,0.5],[0,0],[0.5,0.8],[1,0],[0.5,-0.05],[1.1,0.5],[0,0.5],[0.7,0.3]].map(([u,v])=>place(u,v));
  drawings.push({box:{x:item.x,y:item.y,w:item.w,h:item.h,rotation},filled,kind:body.kind,
    path:body.kind==='line'?[body.x1,body.y1,body.x2,body.y2]:body.points??[],
    bounds:geom.boundsOf([item]),corners:geom.corners(item),visible:regions.map(r=>geom.meets(item,r)),
    hits:points.map(p=>geom.touches(item,p,1.5)),points});
}
save('internal/dashboard/testdata/pi-board.json',{views,regions,drawings});
console.log(views.length,'viewports,',views.flatMap(v=>v.moves).length,'gestures,',drawings.length,'shapes,',drawings.flatMap(d=>d.hits).length,'hit tests');
