// The public example accepts only the two checked-in test portfolios. No
// private repository, credential or live product store is used for a demo.
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const root=fileURLToPath(new URL('../../',import.meta.url));
function snapshotPage(file,runs) {
  const template=readFileSync(join(root,file),'utf8');
  const token='%%HASHISH_DATA%%';
  if(template.split(token).length!==2)throw Error('Expected a single snapshot placeholder in '+file);
  const data=JSON.stringify(runs).replaceAll('<','\\u003c').replaceAll('>','\\u003e').replaceAll('&','\\u0026');
  return template.replace(token,()=>data);
}

export function dashboardFor(runs) {
  return {
    page:snapshotPage('products/board/dashboard.html',runs),
    js:['tiling.js','dashboard.js'].map(name=>readFileSync(join(root,'hashish/internal/canvas',name),'utf8')).join(''),
    css:readFileSync(join(root,'hashish/internal/canvas/dashboard.css'),'utf8'),
    demo:readFileSync(join(root,'products/board/demo.js'),'utf8'),
    ids:['product:system-inventory','product:delivery-pipeline','metric:apis','metric:gateways',
      'metric:quality','metric:security',...runs[0].delivery.services.map(service=>'service:'+service.id)]
  };
}

export function demo() {
  const db=mkdtempSync(join(tmpdir(),'hashish-demo-'));
  try {
    const runs=['portfolio','ready'].map((name,i)=>{
      const file=join(root,'products','fixtures',name+'.json');
      const binary=join(root,'bin',process.platform==='win32'?'hashish.exe':'hashish');
      const run=spawnSync(binary,['pipeline','run',file,'--root',db],{encoding:'utf8',maxBuffer:1048576});
      if(run.status!==(i===0?2:0)) throw Error('Build the native CLI and verify the example portfolios.');
      const report=JSON.parse(run.stdout);
      if(report.schema!=='hashish.pipeline-board/v1'||report.ready!==Boolean(i)) throw Error('Unexpected pipeline result');
      return report;
    });
    const services=Object.fromEntries(runs.map(r=>[r.digest.slice(7),r.delivery.services.map(s=>s.id)]));
    const page=snapshotPage('hashish/internal/pipelines/board.html',runs);
    return {page,services,dashboard:dashboardFor(runs)};
  } finally {
    rmSync(db,{recursive:true,force:true});
  }
}
if(process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  if(process.argv.length!==3)throw Error('Provide a new .mjs output path');
  const {page,services,dashboard}=demo();
  const worker=readFileSync(new URL('worker.mjs',import.meta.url),'utf8');
  const entry='export default createBoard('+[page,services,dashboard].map(x=>JSON.stringify(x)).join(',')+');\n';
  writeFileSync(process.argv[2],worker+entry,{flag:'wx'});
}
