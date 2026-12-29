// Run the pinned pure prompt modules and all assertions in their five
// upstream test files. Record the calls for native replay, without loading
// any project packages, opening a user's files or interpreting a prompt.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/'+name+'.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function execute(text,bindings,answer='undefined'){
  const js=stripTypeScriptTypes(text.replace(/^import [^\n]+$/gm,'').replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+js+'\nreturn '+answer+';')(...Object.values(bindings));
}
const names=['frontmatter','skill-file','template-file','offered','template-args'];
const command=source('sessions/contract').match(/export const COMPACT_COMMAND = "[^"]+";/)[0];
const pi=execute([command,...names.map(n=>source('prompt/'+n))].join('\n'),{},
  '{frontmatterOf,skillFile,templateFile,unpickable,offered,fillTemplate}');
const result={revision,tests:[],files:[],offers:[],fills:[],names:[]};
const texts=new Set();
const scope={
  assert,describe:(_label,fn)=>fn(),it:(label,fn)=>{fn();result.tests.push(label);},
  offered(entries,switches){
    const reply=pi.offered(entries,switches);result.offers.push({entries,...switches,...reply});return reply;
  },
  fillTemplate(body,args,spans){
    const reply=pi.fillTemplate(body,args,spans);
    result.fills.push({body,args,chips:spans,...reply});return reply;
  }
};
for(const member of ['frontmatterOf','skillFile','templateFile']) scope[member]=text=>{
  texts.add(text);return pi[member](text);
};
for(const name of names) execute(source('prompt/test/'+name+'.test'),scope);
for(const text of texts){
  const {body,fields}=pi.frontmatterOf(text),skill=pi.skillFile(text),template=pi.templateFile(text);
  assert.equal(skill.body,body);assert.equal(template.body,body);
  result.files.push({text,body,fields:Object.fromEntries(fields),name:skill.name??'',description:skill.description??'',
    disabled:skill.disableModelInvocation,summary:template.description,hint:template.argumentHint??''});
}
for(const name of ['','review','review all','compact','review-all','Δ','保守','a\tb','a\u00a0b','a\ufeffb']){
  result.names.push({name,reason:pi.unpickable(name)??''});
}
for(const body of ['⚡ $2 / $1 / $2','${1:-$2} | ${@:2:1}','${ARGUMENTS:-sum} $0','${@:0:0}',
  'unchanged','${0:-no} $999999999999999999999999','${@:2} $ARGUMENTS | $1','${1:-missing $2}']){
  const args="☀️  @🧩 foo  'x y'";
  scope.fillTemplate(body,args,[{at:args.indexOf('@'),end:args.indexOf('  \'x')}]);
}
const file=new URL('../hashish/internal/roomplugins/testdata/pi-prompt-files.json',import.meta.url);
const output=JSON.stringify(result,null,2)+'\n';
if(mode==='--write') writeFileSync(file,output);
else assert.equal(readFileSync(file,'utf8'),output,'Prompt fixture differs');
console.log(result.tests.length,'Pi tests',result.files.length,'Markdown inputs',result.offers.length,'lists',
  result.fills.length,'templates',result.names.length,'command names');
