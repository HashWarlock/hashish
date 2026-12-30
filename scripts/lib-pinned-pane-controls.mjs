// Capture the registered keys and invoke Pi's actual command callbacks.
// Rendering effects and its optional menu page do not run in this replay.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const pin=file=>source('plugins/layout/'+file);
function excerpt(text,from,end){
  const i=text.indexOf(from),j=text.indexOf(end,i+from.length);
  assert.ok(i>=0&&j>i,from);
  return text.slice(i,j);
}

export function replayControls() {
  const api=evaluate(pin('tree.ts'),{},'{parsePaneTree,groupOf,keepPanes,neighbourOf,zoomedGroup,applyPaneEdit,panesOf,openPane}');
  const fixture=file=>evaluate(excerpt(pin('test/'+file+'.test.tsx'),'const TREE:',')!;')+')!;',api,'TREE');
  const ordinary=fixture('pane-commands'),hidden=fixture('pane-edits');
  const command=pin('pane-commands.tsx');
  const declarations=excerpt(command,'function behindPrefix','/** A selectable region');
  const callbacks=excerpt(command,'type Focused =','/** Go to tab…\'s page')
    .replace('return { page: <TabsPage at={shared} show={show} /> };','throw Error("menu outside this replay");');
  const registry=[],handlers=new Map();
  const identity=x=>x;
  let mobile=false;
  const {paneCommands,usePaneCommands}=evaluate(declarations+callbacks,{
    ...api,layoutPlugin:{id:identity},messages:{message:identity},
    CloseIcon:{},DockToRightIcon:{},int:identity,opt:identity,
    useNarrowViewport:()=>mobile,useRef:current=>({current}),useLayoutEffect:()=>{},
    command:(_,binding)=>registry.push(binding),useCommand:(binding,run)=>handlers.set(binding.id,run)
  },'{paneCommands,usePaneCommands}');
  paneCommands({});
  const bindings=registry.flatMap(({id,keys})=>keys.map(key=>({id,...(typeof key==='string'?{key}:key)})));
  assert.equal(bindings.length,24);
  const scenarios=[];
  for(const [kind,base] of Object.entries({ordinary,hidden}))for(const narrow of [false,true])
    for(const focused of ['p1','p2','p3'])for(const zoom of [false,true]){
      mobile=narrow;
      handlers.clear();
      const current=api.applyPaneEdit(base,{kind:'activate',pane:focused});
      const tree=zoom?api.applyPaneEdit(current,{kind:'zoom',pane:focused}):current;
      const events=[];
      const props={tree,focused,panes:['p1','p2','p3'].map(pane=>({pane,closable:pane!=='p3'})),
        onChange:edit=>events.push(edit),onClose:closed=>events.push({kind:'close',closed}),
        onFocus:(pane,{by})=>events.push({kind:'focus',pane,by})};
      usePaneCommands({current:null},props);
      const outcomes=[];
      for(const binding of bindings){
        if(binding.id==='select-all')continue;
        const run=handlers.get(binding.id);
        run?.(binding.args);
        outcomes.push(events.splice(0));
      }
      scenarios.push({kind,narrow,focused,zoom,outcomes});
    }
  // Target a 10000 x 10000 measured box so every supplied point is an
  // integral basis point, including exact quarter and equal-distance ties.
  const {targetOn}=evaluate(excerpt(pin('pane-drag.ts'),'const EDGE =','/** How far'),{},'{targetOn}');
  const group={dataset:{paneGroup:'g1'},querySelector:()=>({
    getBoundingClientRect:()=>({left:0,top:0,width:10000,height:10000})
  })};
  const points=[0,1250,2499,2500,2501,5000,7499,7500,7501,8750,10000];
  const drops=points.flatMap(x=>points.map(y=>({x,y,edge:targetOn(group,{closest:()=>null},x,y).edge})));
  const tree=api.openPane(hidden,'p4','p1');
  const edits=[
    {kind:'activate',pane:'p3'},
    {kind:'resize',direction:'row',first:'g1',second:'g2',share:.55},
    {kind:'move',pane:'p2',paneGroup:'g1',before:'p3'}
  ];
  const operations=edits.map(edit=>({before:hidden,edit}));
  operations.push({before:tree,edit:{...edits[1],share:.70}});
  for(const op of operations) {
    op.after=api.applyPaneEdit(op.before,op.edit);
    op.view=api.keepPanes(op.after,id=>id!=='h');
    assert.ok(api.panesOf(op.after).includes('h'));
  }
  save('internal/dashboard/testdata/pi-pane-controls.json',{
    bindings,ordinary,hidden,scenarios,drops,operations,
  });
  console.log(bindings.length,'bindings,',scenarios.length,'command configurations,',drops.length,'drop points');
}
