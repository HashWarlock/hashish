// Pi page failures and web publication. The tests run once with
// Chord's real loader in Chromium and again with a V root and the
// test server's binary Chord loopback. Only pinned files enter the page.
import assert from 'node:assert/strict';
import {spawn,execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {once} from 'node:events';
import {mkdtempSync,rmSync} from 'node:fs';
import {mkdir,writeFile as write,readFile,rm as remove} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve,basename,dirname} from 'node:path';
import {createInterface} from 'node:readline';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {suite,PluginFailures,pagePluginsFacet,PagePlugins,ChordError} from './lib-pinned-failures.mjs';
import {pageBundle} from './lib-pinned-page-plugins.mjs';
import {integration} from './lib-pinned-react.mjs';

const {chromium}=integration('playwright'),{transformSync}=integration('esbuild');
const temp=mkdtempSync(join(tmpdir(),'vroom-plugins-'));
const driver=process.env.HASHISH_REPORT_DRIVER??join(temp,'reports');
const digest=s=>'sha256:'+createHash('sha256').update(s).digest('hex');
let browser,bundle,child,stream,finished;
async function response(){
  let timer;
  try{
    const line=await Promise.race([stream.next(),new Promise((_,reject)=>{
      timer=setTimeout(()=>reject(Error('V driver timed out')),30000);
    })]);
    assert.ok(!line.done,'V driver exited');
    return JSON.parse(line.value);
  }finally{clearTimeout(timer)}
}
async function request(cmd){
  child.stdin.write(JSON.stringify(cmd)+'\n');
  return response();
}
const shell='<header data-title-bar>Vroom</header><main></main>';
const owner=async()=>({name:'anna',owner:true}),person=async()=>({name:'leo',owner:false});
const ServerRuntime={},DESKTOP={width:1280,height:900};
const forbidden=()=>new ChordError({code:'forbidden',message:'Owner only'});
const eventually=async(read,done)=>{
  for(let n=0;n<200;n++){
    const value=await read();
    if(done(value))return value;
    await new Promise(resolve=>setTimeout(resolve,10));
  }
  throw Error('Expected page event not observed');
};
const webFacets=new Set(['example','web-load-failure','unshown','later']);
const fixtureText=source('test/plugins/web-load-failure/web.tsx');
function compile(plugin,text){
  assert.ok(webFacets.has(plugin));
  const self=text.replace('import { defineFacet } from "@earendil-works/pi-roam/v1";','');
  const result=transformSync(self,{loader:'tsx',target:'esnext',format:'cjs'});
  assert.doesNotMatch(result.code,/\brequire\(|\bimport\s*(?:\(|["'])/);
  return {plugin,program:result.code,digest:digest(result.code)};
}
const empty=()=>({added:[],removed:[],changed:[]});
let seq=0,active;
class Site {
  constructor(target,record){
    this.target=target;
    this.userRoot=join(temp,'root-'+(++seq));
    this.record=record;
    this.files=new Map();this.programs=new Map();
    this.plugins={dirty:[]};
    this.errors=[];this.observers=[];
    this.host={registry:async type=>{
      assert.equal(type,ServerRuntime);
      return {value:{plugins:{failures:async observer=>{
        this.observers.push(observer);
        return {value:this.rows};
      }}}};
    }};
    this.rows=[];
    if(target==='pi'){
      this.tracker=new PluginFailures();
      pagePluginsFacet(this.tracker,e=>this.errors.push({kind:'web_plugin_failed',error:e}))({
        serve:(key,factory,params)=>{
          assert.equal(key,PagePlugins);
          this.send=async(who,args)=>{
            if(!params.admit(who))throw forbidden();
            return factory().failed(args);
          };
        }});
    }
  }
  async init(){
    await mkdir(this.userRoot);
    if(this.target==='v')assert.equal(await request({op:'start'}),true);
    await this.apply();
    return this;
  }
  file(plugin){
    assert.ok(webFacets.has(plugin));
    return join(this.userRoot,plugin,'web.ts');
  }
  async edit(file,text){
    const plugin=basename(dirname(file));
    assert.equal(file,this.file(plugin));
    if(text===undefined){
      await remove(file);this.files.delete(plugin);
    }else{
      await mkdir(dirname(file),{recursive:true});
      await write(file,text);
      this.files.set(plugin,file);
    }
    this.plugins.dirty.push(plugin);
  }
  publish(step,input){
    let shown,revision;
    if(this.target==='pi'){
      const state=this.tracker.followed.value;
      if(this.last!==state){this.last=state;this.version=(this.version??0)+1}
      revision=this.version;
      shown=state.find(row=>row.host.kind==='web')?.failed??[];
    }else{
      ({shown,revision}=input);
      this.errors=input.logged.map(plugin=>({kind:'web_plugin_failed',error:{plugin}}));
    }
    if(revision!==this.revision){
      this.revision=revision;
      this.rows=[{host:{kind:'web'},failed:shown}];
      for(const observer of this.observers)observer.advance({kind:'value',value:this.rows});
    }
    this.record.steps.push({step,shown,revision,logged:this.errors.map(e=>e.error.plugin)});
    return shown;
  }
  async apply(){
    const builds=[],next=new Map(),broken=[],diff=empty();
    for(const [plugin,file] of this.files){
      const old=this.programs.get(plugin),text=await readFile(file,'utf8');
      let code;
      try{code=compile(plugin,text)}
      catch(err){
        assert.equal(text,'export default ;\n');
        assert.ok(err.errors?.length);
        // Location text is compiler-specific. Only the build's identity
        // and precedence are compared by the original assertion.
        const lines=['failed to build'];
        broken.push({plugin,lines});builds.push({plugin,digest:'',failed:lines});
        if(old)next.set(plugin,old);
        continue;
      }
      if(!old)diff.added.push(plugin);
      else if(code.digest!==old.digest)diff.changed.push(plugin);
      builds.push({plugin,digest:code.digest,failed:[]});
      next.set(plugin,code);
    }
    for(const plugin of this.programs.keys())if(!next.has(plugin))diff.removed.push(plugin);
    this.programs=next;this.plugins.dirty=[];
    let result;
    if(this.target==='pi'){
      if(this.revision===undefined)this.tracker.webStarted([...next.keys()],broken);
      else this.tracker.webReported(broken,diff);
    }else result=await request({op:'apply',builds});
    const failed=this.publish('apply',result);
    if(this.live&&Object.values(diff).some(names=>names.length))await this.mount();
    return {record:{steps:[{name:'web',hosts:[{kind:'reloaded',failed}]}]}};
  }
  async client(who){
    return {root:fn=>fn({get:async object=>{
      assert.equal(object,PagePlugins);
      return {failed:async args=>{
        let result;
        if(this.target==='pi'){
          try{await this.send(who,args)}
          catch(e){this.publish('refused');throw e}
        }else{
          result=await request({op:'report',person:who.name,args});
          if(result.denied){this.publish('refused',result);throw forbidden()}
        }
        this.publish('report',result);
        return null;
      }};
    }})};
  }
  async close(){
    if(this.closed)return;
    this.closed=true;
    if(this.page){
      try{
        if(this.target==='pi')await this.page.evaluate(()=>window.piClose());
        assert.deepEqual(this.pageErrors,[]);
      }finally{await this.page.close()}
    }
    if(this.target==='v')assert.equal(await request({op:'close'}),true);
    this.observers=[];
  }
  async mount(){
    const p=this.page;
    let attempts,running,result;
    if(this.target==='pi'){
      const data=await p.evaluate(entries=>window.piApply(entries),[...this.programs.values()]);
      ({attempts,running}=data);
      for(const failed of data.reports)await this.send(await owner(),{failed});
    }else{
      result=await request({op:'mount'});
      while(result.load){
        const mod=this.programs.get(result.load);
        assert.equal(result.digest,mod.digest);
        result=await request(await p.evaluate(script=>window.tryFacet(script),mod));
      }
      attempts=result.attempts;
      running=await p.evaluate(markup=>{
        document.querySelector('main').innerHTML=markup;
        const title=document.querySelector('[data-plugin=shell] h2');
        if(!title)throw Error('Missing application root');
        title.setAttribute('data-title-bar','');
        return [...document.querySelectorAll('main [data-plugin]')].map(e=>e.dataset.plugin).filter(s=>s!=='shell');
      },result.markup);
    }
    this.publish('mount',result);
    this.record.mounts.push({attempts,running});
  }
  async open(options){
    assert.equal(options.as,owner);
    if(options.plugins.length){
      assert.deepEqual(options.plugins,['test/plugins/web-load-failure']);
      await this.edit(this.file('web-load-failure'),fixtureText);
      await this.apply();
    }
    const p=this.page=await browser.newPage({viewport:options.viewport,serviceWorkers:'block'});
    p.setDefaultTimeout(8000);
    await p.route('**/*',r=>r.abort());
    const errors=[],unexpected=this.pageErrors=[];
    p.on('pageerror',e=>unexpected.push(e.message));
    p.on('console',m=>{if(m.type()==='error')errors.push(m.text())});
    await p.setContent(this.target==='pi'?shell:'<main></main>');
    await p.addScriptTag({content:bundle});
    return {server:this,open:async path=>{
      assert.equal(path,'/');this.live=true;await this.mount();
    },browser:{errors,wait:expr=>p.waitForFunction(expr)},close:()=>this.close()};
  }
}

async function compare(target){
  const results=[];
  for(const file of ['page-plugins-server','page-plugins']){
    const tests=suite();
    let record;
    async function create(){
      active=new Site(target,record);
      return active.init();
    }
    evaluate(source('test/'+file+'.test.ts'),{
      ...tests.scope,ServerRuntime,PagePlugins,DESKTOP,BROWSER_SKIP:false,owner,person,join,
      onlyBuiltIns:()=>[],manifestOf:name=>JSON.stringify({name}),written:async(path,body)=>{
        assert.equal(path,join(active.userRoot,'example','plugin.json'));
        await mkdir(dirname(path),{recursive:true});await write(path,body)
      },
      pluginFile:async(base,name,file)=>{
        assert.equal(base,active.userRoot);assert.equal(file,'web.ts');return active.file(name);
      },
      writeFile:(file,text)=>active.edit(file,text),rm:file=>active.edit(file),
      until:async(state,fn)=>assert.ok(fn(state)),within:()=>{},eventually,
      testServer:create,openPage:async options=>(await create()).open(options)
    });
    await tests.execute(test=>{
      record={file,title:test.title,steps:[],mounts:[]};
      results.push(record);
    },()=>assert.ok(active.closed,'Server still open'));
    console.log(target,file,results.filter(r=>r.file===file).length,'passed');
  }
  assert.equal(results.length,7);
  return results;
}

try{
  if(!process.env.HASHISH_REPORT_DRIVER){
    execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
      ['-cc','gcc','-cflags','-pipe','-o',driver,'hashish/testing/page_plugins_test.v'],{stdio:'inherit'});
  }
  bundle=await pageBundle();
  browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true});
  const pi=await compare('pi');
  child=spawn(driver,[],{env:{...process.env,HASHISH_PAGE_REPORTS_PIPE:'1'},stdio:['pipe','pipe','inherit']});
  finished=once(child,'exit');
  stream=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  assert.equal(await response(),true);
  const v=await compare('v');
  assert.deepEqual(v,pi);
  child.stdin.end('{"op":"quit"}\n');
  assert.equal((await finished)[0],0);
  save('testing/testdata/pi-page-plugins.json',{cases:pi});
  console.log('Matched',pi.length,'tests,',pi.flatMap(c=>c.steps).length,'host states,',
    pi.flatMap(c=>c.mounts).length,'page mounts and reloads');
}finally{
  await browser?.close();
  if(child&&child.exitCode===null){child.stdin.end();await finished}
  rmSync(temp,{recursive:true,force:true});
}
