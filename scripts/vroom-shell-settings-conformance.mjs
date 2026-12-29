// Only deterministic transforms. Never read or execute a login shell,
// host environment, Windows registry or startup file.
import {posix} from 'node:path';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
const ts=source('plugins/shell-env/login-shell-env.ts');
function fragment(from,to){const a=ts.indexOf(from),b=ts.indexOf(to,a);if(a<0||b<=a)throw Error(from);return ts.slice(a,b)}
const code=fragment('const LOGIN_SHELL_VARIABLES','/** The shell of the server')+
  fragment('function shellKind','/** What shell')+fragment('export function zshSourced','/** The registry keys')+
  fragment('export function parseRegistry','/** How long a shell');
const api=evaluate(code,{...posix},'{loginShellEnv,shellKind,zshSourced,knownFiles,parseRegistry,registryValues}');
const launches=[];
for(const name of ['bash','fish','zsh','sh','ksh','nu','nushell','fake'])for(const custom of [false,true]){
  const shell='/bin/'+name,home='/demo/home';
  const env={HOME:home,SHELL:shell,LOGNAME:'tester',USER:'tester',LANG:'C',PATH:'/bin',TERM:'',TMPDIR:'/tmp/demo',
    UNRELATED:'excluded',...(custom?{ZDOTDIR:home+'/z',XDG_CONFIG_HOME:home+'/config'}:{})};
  const picked=api.loginShellEnv(env);
  const kind=api.shellKind(shell);
  const {files,folders}=kind==='nu'?{files:[],folders:[]}:api.knownFiles(kind,{home,env:picked});
  launches.push({shell,home,env,picked,kind,files,folders});
}
const traces=['','+/demo/.zshrc:1> <sourcetrace>\n+/demo/.zshrc:2> <sourcetrace>',
  ['relative','/proc/self/fd/2','/dev/fd/5','/dev','/demo/name:with space','/device/ok','/procure/ok'].map(x=>'+'+x+':2> <sourcetrace>').join('\n'),
  '+/demo/first:1> <sourcetrace>\n+/demo/bad:no> <sourcetrace>\n+/demo/last:8> <sourcetrace>'].map(raw=>({raw,files:api.zshSourced(raw)}));
const windows=[];
const registry=rows=>rows.map(([n,v,t='REG_SZ'])=>'    '+n+'    '+t+'    '+v).join('\r\n');
for(const userRows of [[],[['THEME','warm']], [['theme','']], [['Theme','changed'],['tHEME','override']],
  [['theme','%root%/%leaf%/%unknown%','REG_EXPAND_SZ']],[['THEME','%ROOT%']],[['THEME','%leaf%','REG_EXPAND_SZ'],['LEAF','user']],
  [['THEME','%theme%','REG_EXPAND_SZ']]])for(const useSystem of [false,true]){
  const user=registry(userRows),system=useSystem?registry([['Theme','system'],['Leaf','leaf'],['other','unused']]):'';
  const env={Root:'C:/demo',Leaf:'fallback',MISS:'not a registry value'};
  const names=['Theme','leaf','MISS'];
  const values=Object.fromEntries(api.registryValues(new Set(names),api.parseRegistry(user),api.parseRegistry(system),env));
  windows.push({names,user,system,env,values});
}
save('internal/roomenv/testdata/pi-shell-settings.json',{launches,traces,windows});
console.log(launches.length,'startup plans,',traces.length,'traces,',windows.length,'Windows precedence and expansion checks');
