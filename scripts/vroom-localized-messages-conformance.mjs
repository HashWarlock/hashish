// Pi's translations plugin at the pinned revision. Only checked data is
// embedded in Vroom. No JavaScript, evaluator or user-supplied patterns.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {createHash} from 'node:crypto';
import {aliases,blob,chord,declarations,edges,languages,mode,paths,plugin,revision,sources,untranslated} from './lib-pinned-catalogs.mjs';
import {integration} from './lib-pinned-react.mjs';
import {source} from './lib-pinned-roam.mjs';
const {parseExpressionAt}=integration('acorn');
process.env.TZ='UTC';
const out=new URL('../hashish/internal/roomlocale/',import.meta.url);
function emit(file,data){
  const text='{\n'+Object.entries({revision,...data}).map(([key,v])=>
    '  '+JSON.stringify(key)+': '+JSON.stringify(v)).join(',\n')+'\n}\n';
  const url=new URL(file,out);
  if(mode==='--write')writeFileSync(url,text);
  else assert.ok(readFileSync(url,'utf8')===text,'Stale file '+file);
}
const manifests=paths.filter(p=>p.endsWith('/plugin.json')&&p.startsWith('plugins/'));
const english={};
for(const file of manifests){
  const {name,title,description}=JSON.parse(blob(file));
  assert.ok(title&&description);english[name]={title,description};
}
const tables=new Map();
const contribute=(registry,value)=>{
  const rows=tables.get(registry)??[];
  rows.push({plugin:'pi.translations',value});
  tables.set(registry,rows);
};
const Translations='Translations',PluginTexts='PluginTexts';
const defineFacet=fn=>fn;
const facet=declarations(plugin+'web.ts','install',{defineFacet,Translations,PluginTexts,languages});
facet({},{contribute});
const report=e=>assert.fail(JSON.stringify(e));
const index=chord.composeTranslations([...tables.get(Translations),
  {plugin:'english',value:sources.flatMap(s=>s.messages.translations)}],{report});
const translated=tables.get(PluginTexts)[0].value;
assert.equal(translated.length,languages.length);
const texts=new Map(translated.map(x=>[x.locale,new Map(Object.entries(x.plugins))]));
// Execute the original catalog, manifest, source and rendering assertions.
// Match arrays across the isolated declaration contexts by value.
const original=source('plugins/translations/test/catalogs.test.ts');
const tests=original.slice(original.indexOf('for (const language of languages)'),original.indexOf('const host = createHost'));
const final=original.slice(original.indexOf('assert.equal(texts.get('),original.indexOf('} finally {'));
const cases=[],running=[];
const samples=[];
const check={...assert,deepEqual:(a,b,m)=>assert.deepEqual(JSON.parse(JSON.stringify(a)),JSON.parse(JSON.stringify(b)),m)};
const filenames=manifests.map(file=>file.slice(8));
const root='file:///repo/plugins/translations/test/catalogs.test.ts';
const globSync=pattern=>{
  if(pattern==='*/plugin.json')return filenames;
  assert.equal(pattern,'*/*messages.ts');
  return paths.filter(p=>p.startsWith('plugins/')&&p.endsWith('messages.ts')).map(p=>p.slice(8));
};
const exposed={};
for(const [id,m] of Object.entries(aliases)){
  exposed[id]={in:lang=>{
    const read=m.in(lang);
    return (key,...args)=>{
      const value=read(key,...args);
      samples.push([lang.locale,m.namespace,key,args,value]);return value;
    };
  }};
}
const env={...exposed,assert:check,globSync,readFileSync:url=>blob(url.pathname.slice(6)),fileURLToPath:url=>url.pathname,
  languages,sources:[...sources],untranslated,describe:(_,f)=>f(),it:(label,f)=>{cases.push(label);running.push(f());},
  texts,host:{registry:()=>({value:index})},Translations,context:{},createLanguage:chord.createLanguage};
const originalCode=tests+final+'\n});\n'+original.slice(original.indexOf('function builtInNames()'));
Function(...Object.keys(env),'"use strict";\n'+stripTypeScriptTypes(originalCode.replaceAll('import.meta.url',JSON.stringify(root))))(...Object.values(env));
await Promise.all(running);
assert.equal(cases.length,16);assert.ok(samples.length>30);
assert.deepEqual(index.locales,['de','en','es','fr','ja','ko','zh-Hans','zh-Hant']);
console.log('Pi cases',cases.length,'rendered assertions',samples.length);

// Determine the public argument shape from the English declaration. Some
// translated functions omit parameters. Calls still use the original shape.
const signatures={};
function signature(s,key,fn){
  if(s.catalog==='debug'&&key==='duration')return 'n';
  const ts=blob(s.file);
  const group=ts.match(new RegExp('\\b'+key+'\\s*:\\s*\\(([^()]*)\\)\\s*(?:[^=]*)=>'));
  assert.ok(group,key);
  const types={'readonly string[]':'l','string[]':'*','string':'s','number':'n','number | null':'?',
    'boolean':'b','keyof typeof RESULT_FORMATS':'d','"first" | "later"':'r'};
  const shape=group[1].split(',').map(v=>v.trim()).filter(Boolean).map(v=>{
    const type=types[v.split(/:\s*/)[1]];
    assert.ok(type,v);return type;
  }).join('');
  assert.equal(shape.replace('*','').length,fn.length);
  return shape;
}
for(const s of sources){
  const shapes={};
  for(const [key,f] of Object.entries(s.messages.translations[0].messages))
    if(typeof f==='function')shapes[key]=signature(s,key,f);
  signatures[s.messages.namespace]=shapes;
}


// Compile the fixed AST to a small set of shared V functions. Only literals
// become data. Reject every unsupported expression, variable and property.
const programs=new Map();
const word=v=>"'"+v.replaceAll('\\','\\\\').replaceAll("'","\\'").replaceAll('$','\\$').replaceAll('\n','\\n')+"'";
function compile(s,key,fn,locale){
  const f=parseExpressionAt(fn.toString(),0,{ecmaVersion:'latest'});
  const where=s.catalog+'.'+key;
  const slots=f.params.map(p=>p.type==='RestElement'?p.argument.name:p.name);
  const fields=[];
  const lit=t=>{assert.equal(typeof t,'string');return 'w['+(fields.push(t)-1)+']'};
  const pos=e=>{
    const p=slots.indexOf(e.name);
    assert.ok(p>=0&&e.type==='Identifier',where+' '+e.name);return p;
  };
  const member=e=>e.type==='MemberExpression'&&e.property.name==='length';
  const length=e=>e.object.name==='parts'&&key==='promptChange'?'parts.len':'a.items('+pos(e.object)+')!.len';
  const vars=new Map();
  const numeric=e=>{
    if(member(e))return 'f64('+length(e)+')';
    if(e.type==='Literal'){assert.ok(Number.isSafeInteger(e.value));return 'f64('+e.value+')';}
    if(e.type==='BinaryExpression'&&e.operator==='-'){
      assert.equal(e.right.value,1);return '('+numeric(e.left)+' - 1)';
    }
    return 'a.num('+pos(e)+')!';
  };
  function condition(e){
    if(e.type==='Identifier')return 'a.truth('+pos(e)+')';
    assert.equal(e.type,'BinaryExpression',where);
    const {operator:op,left:x,right:y}=e;
    assert.ok(['===','>','<','<='].includes(op),op);
    if(y.type==='Literal'&&y.value===null)return 'a.empty('+pos(x)+')';
    if(y.type==='Literal'&&typeof y.value==='string')return 'a.text('+pos(x)+') == '+lit(y.value);
    return numeric(x)+' '+(op==='==='?'==':op)+' '+numeric(y);
  }
  function call(e){
    const [x,opt]=e.arguments;
    const op=e.callee.name;
    switch(op){
      case 'formatTime':{
        if(opt.type==='MemberExpression'){
          assert.equal(opt.object.name,'RESULT_FORMATS');
          return 'a.stamp('+pos(x)+', a.text('+pos(opt.property)+'))!';
        }
        assert.match(opt.name,/^(CLOCK|USED|WHEN|MOMENT|DAY|DAY_IN_YEAR|UNTIL|WEEKDAY|ELEVATED_UNTIL|SHORT_TIME|REFRESHED)$/);
        return 'a.stamp('+pos(x)+', '+word(s.catalog+'.'+opt.name)+')!';
      }
      case 'formatNumber':
        if(!opt)return 'a.number('+numeric(x)+')!';
        assert.match(opt.name,/^(TOKENS|PERCENT|CENTS|DOLLARS|KILODOLLARS|SHORT|COMPACT)$/);
        return 'a.amount('+pos(x)+', '+word(s.catalog==='debug'&&opt.name==='DOLLARS'?'TRACE':opt.name)+')!';
      case 'formatBytes':return 'a.storage('+pos(x)+')!';
      case 'shortTokens':case 'shortDollars':case 'exactDollars':
        return 'a.amount('+pos(x)+', '+word({shortTokens:'DE_TOKENS',shortDollars:'DE_COST',exactDollars:'EXACT'}[op])+')!';
      case 'afterHan':case 'beforeHan':case 'spaced':
        return 'a.space('+expr(x)+', '+String(op!=='beforeHan')+', '+String(op!=='afterHan')+')';
      case 'sentence':return 'a.reason('+pos(x)+')';
      case 'lifetime':return 'a.lifetime('+pos(x)+')!';
      case 'list':return 'a.items('+pos(x)+")!.join('、')";
    }
    const obj=e.callee.object;
    if(e.callee.property?.name==='join'){
      if(where==='debug.promptChange'&&obj.name==='parts')return 'parts.join('+lit(x.value)+')';
      return 'a.items('+pos(obj)+')!.join('+lit(x.value)+')';
    }
    assert.equal(e.callee.property?.name,'format',where);
    if(['LIST','COUNTS'].includes(obj.name))return 'a.joined('+pos(x)+', '+String(obj.name==='COUNTS')+')!';
    assert.ok(['COMPACT','TOKENS','KILODOLLARS'].includes(obj.name));
    return 'a.amount('+pos(x)+', '+word('EN_'+(s.catalog==='debug'?'COMPACT':obj.name))+')!';
  }
  function expr(e){
    switch(e.type){
      case 'Literal':return lit(e.value);
      case 'Identifier':return vars.get(e.name)??('a.text('+pos(e)+')');
      case 'TemplateLiteral':return e.quasis.flatMap((q,i)=>[
        q.value.cooked&&lit(q.value.cooked),e.expressions[i]&&expr(e.expressions[i]),
      ]).filter(Boolean).join(' + ')||"''";
      case 'ConditionalExpression':return '(if '+condition(e.test)+' { '+expr(e.consequent)+
        ' } else { '+expr(e.alternate)+' })';
      case 'CallExpression':return call(e);
      case 'MemberExpression':
        assert.ok([0,1,2].includes(e.property.value));
        return 'a.entry('+pos(e.object)+', '+e.property.value+')!';
      case 'BinaryExpression':
        if(e.operator==='-')return 'a.decimal('+numeric(e)+')';
        assert.equal(e.operator,'+');return expr(e.left)+' + '+expr(e.right);
      case 'LogicalExpression':
        if(e.operator==='??'){assert.equal(e.right.value,'');return expr(e.left);}
        assert.equal(e.operator,'||');
        return '(if '+condition(e.left)+' { '+expr(e.left)+' } else { '+expr(e.right)+' })';
      case 'BlockStatement':{
        for(const def of e.body.slice(0,-1)){
          const [{id,init}]=def.declarations;
          assert.ok(['grant','end'].includes(id.name));vars.set(id.name,expr(init));
        }
        assert.equal(e.body.at(-1).type,'ReturnStatement');return expr(e.body.at(-1).argument);
      }
      default:throw Error('Unhandled '+e.type+' '+where);
    }
  }
  let result,pre='';
  if(['debug.duration','transcript.stepTime','subagents.elapsed','transcript.elapsed','things-page.requestElevationLastedFor'].includes(where))
    result='a.span('+word(where)+')!';
  else if(where==='transcript.leftOut'){
    const prefix=f.body.quasis[0].value.cooked;
    const count=f.body.expressions[0];
    const end=f.body.quasis.at(-1).value.cooked;
    const separator=f.body.quasis[1].value.cooked;
    result=lit(prefix)+' + '+expr(count)+' + '+lit(separator)+' + a.excluded()! + '+lit(end);
    assert.equal(f.body.expressions.length,2);
  }else if(where==='debug.promptChange'){
    pre='mut parts := []string{}\n';
    const values=f.body.body[0].declarations[0].init.callee.object.elements;
    assert.equal(values.length,4);
    for(const el of values){
      assert.equal(el.alternate.name,'undefined');
      pre+='if '+condition(el.test)+' { parts << '+expr(el.consequent)+' }\n';
    }
    result=expr(f.body.body.at(-1).argument);
  }else result=expr(f.body);
  const code=pre+'return '+result;
  if(!programs.has(code))programs.set(code,programs.size+1);
  return {form:programs.get(code),words:fields};
}
function generateV(){
  const funcs=[];
  for(const [body,id] of programs){
    const lines=['\t\t'+id+' {'];
    const width=Math.max(-1,...Array.from(body.matchAll(/w\[(\d+)\]/g),m=>Number(m[1])))+1;
    if(width)lines.push("\t\t\tif w.len != "+width+" { return error('Invalid message fragments') }");
    for(const line of body.split('\n'))lines.push('\t\t\t'+line);
    funcs.push([...lines,'\t\t}'].join('\n'));
  }
  const code='module roomlocale\n\n// Generated by scripts/vroom-localized-messages-conformance.mjs from Pi '+
    revision+'.\n// MIT, see docs/vroom/PI-LICENSE. Edit the generator and regenerate with --write.\n\n'+
    'fn localized_phrase(form int, a LocalValues, w []string) !string {\n\tmatch form {\n'+funcs.join('\n')+
    "\n\t\telse { return error('Unknown plugin message form') }\n\t}\n}\n";
  const file=new URL('localized_phrases.v',out);
  if(mode==='--write')writeFileSync(file,code);
  else assert.ok(readFileSync(file,'utf8')===code,'Stale V message forms');
}


// Build bounded date and unit patterns from the same ICU data as the
// reference. The runtime supplies the actual timestamp, quantity and text.
function formatting(tag){
 const date={};
 const short={timeStyle:'short'},medium={dateStyle:'medium'};
 const wd={weekday:'long'},md={month:'short',day:'numeric'};
 const clock={hour:'2-digit',minute:'2-digit',hourCycle:'h23'};
 for(const [name,options] of Object.entries({medium,short,clock,wd,md,year:{...md,year:'numeric'},
   time:{hour:'numeric',minute:'2-digit'},used:{...md,hour:'numeric',minute:'2-digit'},
   seconds:{...clock,second:'2-digit'},moment:{...medium,timeStyle:'medium'},since:{...medium,...short},
   elevated:{dateStyle:'short',...short}})){
   const df=new Intl.DateTimeFormat(tag,options);
   const parts=(m,h)=>df.formatToParts(Date.UTC(2026,m,3,h,5,6));
   const get=(m,h,kind)=>parts(m,h).find(p=>p.type===kind)?.value??'';
   const pattern=parts(0,3).map(({type,value})=>{
     if(type==='literal')return '='+value;
     if(type==='hour')return 'hour'+df.resolvedOptions().hourCycle+value.length;
     if(type==='day'||type==='year')return type+value.length;
     assert.ok(['weekday','dayPeriod','month','minute','second'].includes(type),type);return type;
   });
   date[name]={pattern,months:pattern.includes('month')?Array.from({length:12},(_,m)=>get(m,3,'month')):[],
     periods:pattern.includes('dayPeriod')?Array.from({length:24},(_,h)=>get(0,h,'dayPeriod')):[]};
 }
 const days=Array.from({length:7},(_,i)=>new Intl.DateTimeFormat(tag,wd).format(Date.UTC(2026,0,5+i)));
 const lists={};
 for(const type of ['unit','conjunction']){
   const f=new Intl.ListFormat(tag,{type});
   const mask=values=>f.formatToParts(values).map(p=>p.type==='element'?'#':p.value).join('').split('#');
   const a=mask(['A','B']),b=mask(['A','B','C','D']);
   lists[type]=[a[1],...b.slice(1,-1)];
 }
 const numbers={};
 const usd={style:'currency',currency:'USD',...(tag.startsWith('zh-')?{currencyDisplay:'narrowSymbol'}:{})};
 function pattern(name,opts,loc=tag){
   const f=new Intl.NumberFormat(loc,opts);
   const measure=n=>{
     const tokens=f.formatToParts(n);
     const i=tokens.findIndex(t=>t.type==='integer'),j=tokens.findLastIndex(t=>['integer','fraction'].includes(t.type));
     const join=xs=>xs.map(t=>t.value).join('');
     return [join(tokens.slice(0,i)),join(tokens.slice(j+1))];
   };
   const affixes=[0,1,2].map(measure);
   const powers=[0],units=[measure(1)];
   if(opts.notation==='compact'){
     for(let power=1;power<=15;power++){
       const parts=f.formatToParts(10**power);
       const digits=parts.filter(p=>p.type==='integer').map(p=>p.value).join('');
       const scale=power+1-digits.length;
       if(scale!==powers.at(-1)){powers.push(scale);units.push(measure(10**power));}
     }
   }
   numbers[name]={affixes,powers,units};
 }
 for(const unit of ['byte','kilobyte','megabyte','gigabyte','terabyte','hour','minute','second'])
   pattern(unit,{style:'unit',unit,unitDisplay:['hour','minute','second','byte'].includes(unit)?'long':'short',maximumFractionDigits:1});
 pattern('usd',usd);pattern('percent',{style:'percent'});
 const compact={notation:'compact',maximumFractionDigits:1};
 pattern('compact',compact);pattern('cost',{...usd,...compact});
 pattern('latin',compact,'en');pattern('dollars',{...usd,...compact},'en');
 return {date,days,lists,numbers,edges:edges[tag]??[]};
}

function variants(ns,key,shape){
 const rows=[];
 for(let i=0;i<4;i++){
   const texts=['','Run','計画','Ready?'];
   const amounts=[0,1,3,12345];
   const lists=[[],['A'],['A','B'],['A','B','C']];
   const args=[];
   for(const kind of shape){
     if(kind==='*'){args.push(...lists[i]);continue;}
     const val={
      n:amounts[i],s:texts[i],b:i%2===0,d:['date','time','year','time'][i],
      l:ns==='pi.home'&&key==='tagline'?['A','Brève','文']:lists[i],
      r:i%2===0?'first':'later','?':i===0?null:amounts[i],
     }[kind];
     assert.notEqual(val,undefined);
     args.push(ns==='pi.radius'&&['lastSeen','expires'].includes(key)?'2026-11-03T14:05:06Z':val);
   }
   rows.push(args);
 }
 return rows;
}
const extra={
 'pi.transcript':{
   costFigureName:[0.031,0.000019,1.005,0.00555,98.99,1222.52],
   costLessThan:[0.01],costCents:[12.4,99.995],costDollars:[100.4],
   costCompact:[1234,999499,999950,1000000,34900000,3000000000],
   tokenCount:[999,999.5,1000,1234,999500,999950,1000000,1230000000],
   stepTime:[999.5,1000,9324,59999,60000,65879],elapsed:[61,3601],share:[0.712],
   sentBefore:[Date.UTC(2025,2,6,7,5)],sentThisWeek:[Date.UTC(2025,10,27,19,39)]},
 'pi.backup':{since:[Date.UTC(2026,10,3,14,5),Date.UTC(2024,1,29,0,9)]},
 'pi.debug':{duration:[999.5,1000,5678,65999,119999],bytes:[1,1000,1234567,3400000000]},
 'pi.providers':{lifetime:[60,120,3600,86400]},
 'pi.subagents':{elapsed:[60,61,3600,3691]},
 'pi.things.page':{requestElevationLastedFor:[59,60,91,1440,3520,10080,30240]},
};
let keys=0,functions=0,probes=0;
const checks={};
for(const locale of index.locales){
 const lang=chord.createLanguage(locale,index,report);
 const plugins=locale==='en'?english:Object.fromEntries(texts.get(locale));
 const catalogs={},digests={};
 for(const s of sources){
  const ns=s.messages.namespace,forms=index.catalogs.get(ns).get(locale).value.messages;
  const literals={},calls={},parts=[];
  const read=s.messages.in(lang);
  for(const key of Object.keys(forms).sort()){
    const val=forms[key];keys++;
    if(typeof val==='string'){
      literals[key]=val;parts.push(read(key));continue;
    }
    functions++;
    const shape=signatures[ns][key];
    calls[key]={...compile(s,key,val,locale),shape};
    for(const args of variants(ns,key,shape)){
      const value=read(key,...args);
      assert.equal(typeof value,'string');
      parts.push(value);probes++;
    }
    for(const input of extra[ns]?.[key]??[])samples.push([locale,ns,key,[input],read(key,input)]);
  }
  catalogs[ns]={literals,calls};
  digests[ns]=createHash('sha256').update(parts.join('\0')).digest('hex');
 }
 const labels=Object.keys(plugins).sort().flatMap(k=>[k,plugins[k].title,plugins[k].description]);
 checks[locale]={digests,plugins:createHash('sha256').update(labels.join('\0')).digest('hex')};
 emit('localized/'+locale+'.json',{locale,plugins,formats:formatting(locale),catalogs});
}
generateV();
const examples=samples.map(([locale,namespace,key,args,value])=>({locale,namespace,key,args,value}));
emit('testdata/localized.json',{checks,examples});
console.log({keys,functions,probes,examples:examples.length,forms:programs.size});
