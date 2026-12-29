// Execute only the pinned page helper and its test callbacks in a blank,
// network-isolated context. Record DOM observations for the native V suite.
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';

export async function compareInsertText(implementation,callbacks,mentionType) {
  const {chromium}=createRequire(import.meta.url)('playwright');
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  try {
    const page=await browser.newPage({serviceWorkers:'block'});
    const requests=[];
    await page.route('**/*',route=>{requests.push(route.request().resourceType());return route.abort();});
    const traces=await page.evaluate(async ({implementation,callbacks,mentionType})=>{
      const cases=[],results=[];
      let setup,cleanup,name;
      const equal=(a,b)=>{if(a!==b)throw new Error('Pi assertion failed: '+name);};
      const bindings={assert:{equal,deepEqual:(a,b)=>equal(JSON.stringify(a),JSON.stringify(b)),
        throws:(run,re)=>{try{run();}catch(e){equal(re.test(e.message),true);return;}throw new Error('missing refusal');}},
        describe:(_name,fn)=>fn(),it:(name,run)=>cases.push({name,run}),
        beforeEach:fn=>{setup=fn;},afterEach:fn=>{cleanup=fn;},
      };
      const apply=Function('"use strict";\n'+implementation+'\nreturn applyText;')();
      function point(element,node,offset) {
        if(node===element)return {node:-1,offset};
        return {node:[...element.childNodes].indexOf(node),offset};
      }
      function snapshot(element) {
        const selection=document.getSelection();
        const parts=[...element.childNodes].map(n=>({element:n.nodeType===1,text:n.textContent}));
        if(!selection.rangeCount)return {parts,owner:'none'};
        const range=selection.getRangeAt(0);
        if(!element.contains(range.commonAncestorContainer))return {parts,owner:'other'};
        return {parts,owner:'field',start:point(element,range.startContainer,range.startOffset),
          end:point(element,range.endContainer,range.endOffset)};
      }
      function insertText(field,text) {
        const before=snapshot(field),events=[];
        const event=ev=>events.push({kind:ev.type,input_type:ev.inputType,data:ev.data,
          bubbles:ev.bubbles,composed:ev.composed,cancelable:ev.cancelable,prevented:ev.defaultPrevented});
        const types=['beforeinput','input','keydown','keyup','keypress'];
        for(const type of types)field.addEventListener(type,event);
        let refused=false;
        try{apply(field,text);}
        catch(error){refused=true;throw error;}
        finally{
          for(const type of types)field.removeEventListener(type,event);
          results.push({name,text,before,after:snapshot(field),events,refused});
        }
      }
      Function(...Object.keys(bindings),'insertText','"use strict";\n'+callbacks)(...Object.values(bindings),insertText);
      equal(cases.length,4);
      for(const sample of cases) {
        name=sample.name;setup();
        try{sample.run();}finally{cleanup();}
      }
      for(const [label,content,lo,hi,text] of [
        ['replace a selection','left right',5,10,'now'],
        ['multilingual','A😀B',3,3,'東京'],
        ['emoji replaces a selection','абв',0,2,'🚀'],
        ['combining mark','cafe',4,4,'\u0301'],
        ['line break','ab',1,1,'\n'],
        ['empty field','',0,0,'@Leo hello'],
      ]) {
        name=label;
        const field=document.createElement('div');
        document.body.append(field);field.contentEditable='true';field.textContent=content;
        const node=field.firstChild??field;
        document.getSelection().setBaseAndExtent(node,lo,node,hi);
        insertText(field,text);
        field.remove();
      }
      for(const [from,lo,to,hi] of [[0,1,2,2],[-1,1,2,1],[0,2,-1,2],[-1,0,-1,3]]) {
        name='replace across an inline chip';
        const field=document.createElement('div'),chip=document.createElement('span');
        chip.textContent='@Leo';chip.contentEditable='false';field.contentEditable='true';
        field.append('ask ',chip,' now');document.body.append(field);
        const node=i=>i===-1?field:field.childNodes[i];
        document.getSelection().setBaseAndExtent(node(from),lo,node(to),hi);
        insertText(field,' • ');
        field.remove();
      }
      // Use the actual mentions suite helper to observe a whole commit
      // and the subsequent insertion without an extra click.
      const message=document.createElement('div');
      message.contentEditable='true';message.dataset.message='';document.body.append(message);
      const type=Function('insertText','"use strict";\n'+mentionType+'\nreturn type;')(insertText);
      let clicks=0;
      const user={click:async node=>{clicks++;node.focus();document.getSelection().collapse(node,0);}};
      name='mention typing helper';
      await type({user},'ask @Leo');
      await type({user},' ');
      equal(clicks,1);equal(message.textContent,'ask @Leo ');
      message.remove();
      return results;
    },{implementation,callbacks,mentionType});
    assert.deepEqual(requests,[]);
    assert.equal(traces.length,17);
    assert.equal(traces.filter(t=>t.refused).length,2);
    assert.equal(traces.filter(t=>t.events.length===1).length,1);
    return traces;
  } finally {await browser.close();}
}
