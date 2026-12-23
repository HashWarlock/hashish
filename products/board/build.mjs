// The public example accepts only the two checked-in test portfolios. No
// private repository, credential or live product store is used for a demo.
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const root=fileURLToPath(new URL('../../',import.meta.url));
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
    const template=readFileSync(join(root,'hashish/internal/pipelines/board.html'),'utf8');
    const page=template.replace('%%HASHISH_DATA%%',()=>JSON.stringify(runs).replaceAll('<','\\u003c'));
    return {page,services};
  } finally {
    rmSync(db,{recursive:true,force:true});
  }
}
if(process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  if(process.argv.length!==3)throw Error('Provide a new .mjs output path');
  const {page,services}=demo();
  const worker=readFileSync(new URL('worker.mjs',import.meta.url),'utf8');
  const entry='export default createBoard('+JSON.stringify(page)+','+JSON.stringify(services)+');\n';
  writeFileSync(process.argv[2],worker+entry,{flag:'wx'});
}
