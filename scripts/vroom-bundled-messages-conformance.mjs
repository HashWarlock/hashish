// Compile pinned Pi catalog expressions to native V. Standalone host code
// never loads executable translations or evaluates JavaScript. MIT, PI-LICENSE.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {evaluate,source,save,revision} from './lib-pinned-roam.mjs';
import {integration} from './lib-pinned-react.mjs';
import {translationReference} from './vroom-translations-reference.mjs';

process.env.TZ='UTC';
const {parseExpressionAt}=integration('acorn');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const {projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
const chord=await translationReference(git,revision,projects);
const plugin=name=>({messages:rows=>chord.defineMessages(name,rows)});
const checkCatalog=evaluate(source('test/things/catalog.ts'),{assert,plugin},'checkCatalog');
const {formatTime,formatNumber}=evaluate(git('cat-file','blob',revision+':packages/chord/src/surfaces/format.ts'),
  {currentLanguage:chord.currentLanguage},'{formatTime,formatNumber}');
const formatBytes=evaluate(source('src/api/v1/shared/format-bytes.ts'),{formatNumber},'formatBytes');
const language=locale=>chord.createLanguage(locale,{catalogs:new Map(),own:new Map(),locales:[]},()=>{});
const plugins=['backup','chrome','environments','files','harness','html-widgets','markdown-documents',
  'mentions','ports','prompt','radius','secrets','sessions','sign-in','ssh','tools','transcript','vcs'];
const quote=s=>"'"+s.replaceAll('\\','\\\\').replaceAll("'","\\'").replaceAll('$','\\$')
  .replaceAll('\n','\\n').replaceAll('\r','\\r').replaceAll('\t','\\t')+"'";
const symbol=name=>'phrases_'+name.replaceAll('-','_');

// Closed grammar. Parameter names are replaced by indexes. Every emitted
// identifier is local, and imported calls are restricted to known formatters.
function compile(name,key,fn){
  const arrow=parseExpressionAt(fn.toString(),0,{ecmaVersion:'latest'});
  assert.equal(arrow.type,'ArrowFunctionExpression');
  const pos=e=>{
    assert.equal(e.type,'Identifier');
    const index=arrow.params.findIndex(p=>p.name===e.name);
    assert.ok(index>=0);
    return index;
  };
  const length=e=>e.type==='MemberExpression'&&e.property.name==='length';
  const number=e=>length(e)?'f64(a.items('+pos(e.object)+')!.len)':
    e.type==='Literal'&&Number.isSafeInteger(e.value)?'f64('+e.value+')':'a.num('+pos(e)+')!';
  function condition(e){
    if(e.type==='Identifier')return 'a.truth('+pos(e)+')';
    assert.equal(e.type,'BinaryExpression');
    const {operator:op,left:x,right:y}=e;
    assert.ok(['===','>','<='].includes(op),op);
    if(y.type==='Literal'&&y.value===null)return 'a.empty('+pos(x)+')';
    if(y.type==='Literal'&&typeof y.value==='string')return 'a.text('+pos(x)+') == '+quote(y.value);
    return number(x)+' '+(op==='==='?'==':op)+' '+number(y);
  }
  function call(e){
    const [x,opt]=e.arguments;
    switch(e.callee.name){
      case 'formatTime':
        assert.match(opt.name,/^(CLOCK|USED|WHEN|MOMENT|DAY|DAY_IN_YEAR|UNTIL|WEEKDAY)$/);
        return 'a.date('+pos(x)+', '+quote(name+'.'+opt.name)+')!';
      case 'formatNumber':
        if(opt)assert.match(opt.name,/^(TOKENS|PERCENT|CENTS|DOLLARS|KILODOLLARS|SHORT)$/);
        return opt?'a.figure('+pos(x)+', '+quote(opt.name)+')!':'a.number('+number(x)+')!';
      case 'formatBytes':return 'a.bytes('+pos(x)+')!';
      case 'exactDollars':return "a.figure("+pos(x)+", 'EXACT')!";
      case 'sentence':return 'a.sentence('+pos(x)+')';
    }
    if(e.callee.property?.name==='join')return 'a.items('+pos(e.callee.object)+')!.join('+quote(x.value)+')';
    assert.equal(e.callee.object?.name,'LIST');
    assert.equal(e.callee.property.name,'format');
    if(x.type==='CallExpression'){
      assert.equal(name+'.'+key,'transcript.leftOut');
      return 'a.exclusions()!';
    }
    return 'a.list('+pos(x)+')!';
  }
  function expression(e){
    switch(e.type){
      case 'Literal':return quote(e.value);
      case 'Identifier':return 'a.text('+pos(e)+')';
      case 'TemplateLiteral':return e.quasis.flatMap((q,i)=>[
        q.value.cooked&&quote(q.value.cooked),e.expressions[i]&&expression(e.expressions[i]),
      ]).filter(Boolean).join(' + ')||"''";
      case 'ConditionalExpression':return '(if '+condition(e.test)+' { '+expression(e.consequent)+
        ' } else { '+expression(e.alternate)+' })';
      case 'CallExpression':return call(e);
      case 'MemberExpression':
        assert.equal(e.property.value,0);
        return 'a.first('+pos(e.object)+')!';
      default:throw Error('Unhandled '+e.type+' '+name+'.'+key);
    }
  }
  if(name==='transcript'&&['elapsed','stepTime'].includes(key))
    return 'a.duration('+String(key==='stepTime')+')!';
  return expression(arrow.body);
}

// Exercise both sides of the catalog's branches with typed values as well
// as the samples Pi actually supplies to checkCatalog.
function typed(ts,key,count,variant,plugin){
  const signature=ts.match(new RegExp('\\b'+key+'\\s*:\\s*\\(([^()]*)\\)\\s*(?:[^=]*)=>'));
  assert.ok(signature,plugin+'.'+key);
  const params=signature[1].split(',').map(v=>v.trim()).filter(Boolean);
  assert.equal(params.length,count);
  return params.map((p,i)=>{
    const [arg,type]=p.split(/:\s*/);
    switch(type){
      case 'readonly string[]':return [['A'],['A','B'],['A','B','C']][variant];
      case 'boolean':return variant===0;
      case '"first" | "later"':return variant===0?'first':'later';
      case 'string':return plugin==='radius'&&arg==='at'?'2026-11-08T14:05:59Z':
        variant===0?'':variant===1?'Review #'+(i+1):'Ready?';
      case 'number | null':if(variant===0)return null;
        // Fall through for present values.
      case 'number':return [0,2+i,1794146759000][variant];
      default:throw Error(p);
    }
  });
}
const words={},suites=[],figures=[],dispatch=[],bodies=[];
let cases=0,functions=0,keys=0;
for(const name of plugins){
  const read=file=>source('plugins/'+name+'/'+file+'.ts');
  const ts=read('messages');
  const maker=ts.match(/export const messages = (\w+)\.messages/)[1];
  const api=evaluate(ts,{formatNumber,formatBytes,formatTime,[maker]:evaluate(read('plugin'),{plugin},maker)},
    name==='vcs'?'{messages,treeLineCount}':name==='transcript'?'{messages,costFigure}':'{messages}');
  const {messages}=api;
  const namespace=messages.namespace;
  const original=messages.translations[0].messages;
  const tests=[],examples=[],samples={},literals={},arities={},rows=[];
  const seen=new Set();
  function observe(locale,key,args,value){
    const identity=JSON.stringify([locale,key,args]);
    if(!seen.has(identity)){
      examples.push({locale,key,args,value});
      seen.add(identity);
    }
    return value;
  }
  // The original figure assertions use messages.in(), while the other
  // catalogs call checkCatalog with the original, unmodified Messages.
  const locales=new WeakMap();
  const traced=new Proxy(messages,{get(target,property){
    if(property!=='in')return target[property];
    return lang=>{
      const t=target.in(lang);
      const f=(key,...args)=>observe(lang.locale,key,args,t(key,...args));
      locales.set(f,lang.locale);
      return f;
    };
  }});
  const capture=helper=>(t,amount)=>{
    const value=api[helper](t,amount);
    figures.push({helper,locale:locales.get(t),amount,value});
    return value;
  };
  evaluate(read('test/messages.test'),{
    assert,describe:(_,fn)=>fn(),it:(title,fn)=>{fn();tests.push(title);},
    messages:traced,createLanguage:chord.createLanguage,costFigure:capture('costFigure'),
    treeLineCount:capture('treeLineCount'),checkCatalog:(m,args={})=>{
      Object.assign(samples,args);
      checkCatalog(m,args);
    },
  });
  assert.ok(tests.length>0);
  const en=messages.in(language('en-US'));
  for(const [key,val] of Object.entries(original)){
    keys++;
    if(typeof val==='string'){literals[key]=val;continue;}
    functions++;
    arities[key]=val.length;
    const args=samples[key]??Array(val.length).fill(1);
    if(name==='transcript'&&key==='leftOut')args[1]='2 MB';
    if(name==='transcript'&&['joined','uploadsFailed','uploadStranded','uploadUnheld','leftOut'].includes(key))
      args[0]=['notes.txt'];
    if(name==='transcript')samples[key]=args;
    const render=values=>observe('en-US',key,values,en(key,...values));
    render(args);
    for(let i=0;i<3;i++)render(typed(ts,key,val.length,i,name));
    if(name==='transcript'&&key==='stepTime')for(const ms of [999.5,1000,9234,10000,59999,60000,65879])render([ms]);
    if(name==='chrome'&&key==='groupNames')render([[]]);
    rows.push('\t\t'+quote(key)+' { '+compile(name,key,val)+' }');
  }
  if(rows.length){
    dispatch.push('\t\t'+quote(namespace)+' { '+symbol(name)+'(key, a)! }');
    bodies.push('fn '+symbol(name)+'(key string, a PhraseValues) !string {\n\treturn match key {\n'+
      rows.join('\n')+"\n\t\telse { return error('Unknown catalog function') }\n\t}\n}");
  }
  words[namespace]={literals,arities};
  suites.push({namespace,tests,samples,examples,count:Object.keys(original).length});
  cases+=tests.length;
}
const file=new URL('../hashish/internal/roomlocale/phrases.v',import.meta.url);
const body='module roomlocale\n\n// Generated by scripts/vroom-bundled-messages-conformance.mjs from Pi '+
  revision+'.\n// MIT, see docs/vroom/PI-LICENSE. Edit the generator and regenerate with --write.\n\n'+
  'fn phrase(namespace string, key string, a PhraseValues) !string {\n\treturn match namespace {\n'+
  dispatch.join('\n')+"\n\t\telse { return error('Unknown plugin catalog') }\n\t}\n}\n\n"+bodies.join('\n\n')+'\n';
if(process.argv[3]==='--write')writeFileSync(file,body);
else assert.ok(readFileSync(file,'utf8')===body,'Regenerate phrases.v');
save('internal/roomlocale/english.json',{words});
save('internal/roomlocale/testdata/phrases.json',{suites,figures});
console.log({suites:suites.length,cases,keys,functions,examples:suites.reduce((n,s)=>n+s.examples.length,0),figures:figures.length});
