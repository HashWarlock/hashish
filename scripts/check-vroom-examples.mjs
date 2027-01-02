// Build independent examples two at a time. Each runs against its own
// disposable store. Finish this whole step before timing any benchmark.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
import {promisify} from 'node:util';

const run=promisify(execFile);
const compiler=resolve('.tools/v',process.platform==='win32'?'v.exe':'v');
const cc=process.argv[2]??(process.platform==='darwin'?'clang':'gcc');
assert.ok(['gcc','clang'].includes(cc) && process.argv.length<=3);
const checks=[
  ['plugin-sources',['Checkout | A dependency was switched off after preview. Installation refused.',
    'Install  | Review and its dependency were enabled together.',
    'Restart  | A second owner sees both plugins.',
    'Access   | Worker denied. Review still needs Base.',
    'Catalog  | Both switches saved. Runtime confirmation pending.',
    'Agent    | Listed the catalog. Switch denied. No change saved.']],
  ['source-control',['Checkout | Review 2.0.0 is available.',
    'Restart  | The previous check was restored.',
    'Update   | The revision changed. Vroom refused the stale update.']],
  ['session-recovery',['Checkout saved two pending reviews.',
    'Quality resumed. The archived review stayed closed.',
    'The auditor kept the read tool setting. Alex retained a private folder history.',
    'Quality finished. The duplicate report was ignored.']],
  ['product-pages',['Checkout API · Under review','Checkout API · Approved','Access revoked']],
  ['page-plugins',['Checkout | Release review opened.',
    'Update   | The previous view stayed available. The owner reported one failure.',
    'Recovery | The revised view opened. The failure cleared.',
    'Access   | The view closed after revocation.']],
  ['board-view',['Checkout board opened.','Added a release note. The second viewer sees it.',
    'Undo removed the note. A repeated command was refused.']],
  ['board-worker',['Checkout board saved. Two items with a PNG preview.',
    'Viewer access applied. Drawing refused. Text reference available.',
    'One private review survived a restart and retry. The sender stayed pseudonymous.']],
  ['model-tools',['Billing  |  Review saved before dispatch.','Recovery |  Open cases require review.',
    'Access   |  Cached result withheld.']],
  ['backup-stream',['Inventory |  Access denied.','Billing   |  Review saved.','Recovery  |  Review approved',
    'Retry     |  Already saved. No bytes sent.']],
  ['byte-methods',['Inventory |  Access denied.','Billing   |  1048576 bytes verified.']],
  ['item-access',['Billing   | Sam can view the release plan only.','Archive   | The plan is unavailable.',
    'Revoke    | Plan access removed. Inventory Editor access retained.']],
  ['invitations',['Billing   | Sam joined as Viewer.','Restart   | Viewer access restored. Link reuse denied.',
    'Revoke    | Billing access removed. Inventory Editor access retained.']],
  ['roster',['Reviewers | Sam has viewer access.','Restart   | Access suspended pending roster verification.',
    'Billing   | Restored viewer access from the saved grant.']],
  ['thing-recovery',['Billing  |  Cleanup interrupted.','Recovery |  Restored the cleanup job and its review association.',
    'Review   |  Waiting for the review plugin.','Billing  |  Review removed. No pending jobs.']],
  ['compiled-facets',['Reader   |  Review denied.','Casey    |  Hold for review',
    'Worker   |  Hold for review','Recovery |  Hold for review']],
  ['folder-installs',['Billing  |  Release checks use 1.0.0.','Billing  |  Waiting for a matching lockfile.',
    'Billing  |  Release checks use 1.3.0.']],
  ['case-waits',['Billing  |  Review saved.','Worker   |  Generation 2 restored.','Billing  |  Ready for owner review.']],
  ['interface-kits',['Vaults   |  6 checks passed.','Billing  |  Inventory cannot load the Billing record.']],
  ['plugin-testing',['Billing  |  Check saved. Restarting the worker.','Review   |  No critical findings.',
    'Billing  |  Ready for owner review.']],
  ['plugin-registry',['Review   |  inventory before platform','Billing  |  Inventory reviewed the release.',
    'Billing  |  Platform reviewed the release.']],
  ['coding',['Billing  |  Review opened in inventory.','Review   |  Plan attached after restart.',
    'Review   |  Inventory is ready for version 2.4.0.']],
  ['subagents',['Billing  |  Reviewer can inspect. Release stays with the owner.',
    'Review   |  No critical findings. Ready for owner review.','Billing  |  One report received after restart.']],
  ['settings',['Dispatch opened the planning view.','The dashboard switched to release review.',
    'Work access withdrawn. The saved notice is no longer valid.']],
  ['environment',['Tools run on this-device in inventory.','Inventory is ready for release.',
    'No machine is available.','Work permission withdrawn. Launch refused.']],
  ['image-inputs',['Billing  |  Resized from 400x100 to 200x50. Multiply coordinates by 2.00 to map them to the original.',
    'Billing  |  Damaged chart omitted','Billing  |  Billing trend','Billing  |  Compare the last four runs.']],
  ['git-review',['Billing  |  billing compared with main','Billing  |  Clear the billing check',
    'Billing  |  release.md  +2  -1','Billing  |  +Ready for review','Billing  |  +Ship on Friday',
    'Billing  |  Draft restored on line 2']],
  ['document-tools',['Billing  |  Ship on Friday.','Review   |  Ship on Monday.',
    'Billing  |  Full rewrite denied']],
  ['reviews',['Billing  |  Two edits merged','Billing  |  Review restored','Billing  |  One agent reply']],
  ['workspace',['Billing  |  2 review files','Billing  |  Partial download verified, replay blocked','Billing  |  Found release.md','Billing  |  Saved @Release once','Billing  |  review.markdown / review.text','Billing  |  Release approved','Billing  |  Private folder blocked','Billing  |  Attachment saved, reader notified']],
  ['search',['Billing  |  Invoice review approved','Billing  |  Opened the original entry']],
  ['surfaces',['Billing  |  1,234 checks','Billing  |  1.234 Tests','Billing  |  Tests 1.234','Billing  |  1.234 Tests']],
  ['relay',['Billing  |  Remote access off','Billing  |  Reviewer connected','Billing  |  Release view restored','Billing  |  Reviewer disconnected']],
  ['terminal-recovery',['Billing  |  Terminal connected','Billing  |  Review complete','Billing  |  Resized to 112 x 34','Billing  |  Terminal restored']],
  ['terminal-stream',['billing > status','Billing  |  0 critical findings','Pipeline  |  10 of 10 services ready','Billing  |  Access revoked and screen cleared']],
  ['terminal-actions',['Billing  |  Review text copied','Billing  |  Link declined','Billing  |  Changed attachment blocked']],
  ['codemode',['Billing  |  Direct call blocked','Billing  |  Waiting for review','Billing  |  Approved']],
  ['mcp-catalog',['Billing  |  Review complete','Billing  |  Previous tool withdrawn','Billing  |  Release approved']],
  ['turn-telemetry',['Billing  |  resumed  |  done','Collector  |  2 spans  |  0 active tasks']],
  ['telemetry-link',['Offline  |  1 queued','Sender  |  1 confirmed  |  1 unconfirmed','Collector  |  2 spans']],
  ['provider-stream',['Review in progress','Billing review complete.']],
  ['conversations',['Billing fork restored the saved agent.']],
  ['task-session',['Billing approved']],
  ['summary',['Billing summary saved once. No provider usage.']],
  ['turns',['Billing passed review. Start a staged rollout.']],
  ['memory/shared',['Receipts 1 and 1','Stale preparation rejected','Conversations {"items":[{"id":1}]}']],
  ['journal',['Confirmed change 1','Confirmed change 2','Writer sees Hold',
    'Reader before refresh sees Review','Reader after refresh sees Hold',
    'Reopened history at change 1 shows Review','Reopened current decision is Hold']],
  ['sqlite',['Committed change 1','Committed change 2','Stale retry rejected',
    'Reader before refresh sees pending','Reader after refresh sees running','Next ID after reopening is 3']],
  ['documents',['Saved  |  1 open  |  Hold','During edit  |  1 open  |  Hold',
    'After cancellation  |  1 open  |  Hold','Reopened  |  0 open  |  Ship']],
  ['registry',['Billing  |  Billing team  |  Hold','Billing  |  Platform  |  Hold','Billing  |  Platform  |  Ship']],
  ['jobs',['Queued  |  1 run','Checked  |  Billing','Reopened  |  1 check  |  passed','Complete  |  0 active']],
  ['persistence',['Billing API  |  revision 1  |  1 open','Reopened  |  revision 2  |  0 open']],
  ['tool-output',['Build passed','Ready','Omitted  |  517 lines  |  6742 bytes']],
];
// Reuse the same binary for the pipe and the foreground console.
async function execute(name,path) {
  if(name!=='terminal-recovery' || process.platform==='win32')
    return run(compiler,['-cc',cc,'run',path],{encoding:'utf8'});
  const dir=await mkdtemp(resolve(tmpdir(),'vroom-tty-'));
  try {
    const exe=resolve(dir,'client');
    await run(compiler,['-cc',cc,'-o',exe,path]);
    const result=await run(exe,[],{encoding:'utf8',timeout:60000});
    const pty=await run('python3',['test/integration/vroom-recovery.py',exe],{timeout:60000});
    console.log(pty.stdout.trim());
    return result;
  } finally {
    await rm(dir,{recursive:true,force:true});
  }
}
async function check([name,expected]) {
  const path='examples/vroom/'+name;
  const start=performance.now();
  const {stdout,stderr}=await execute(name,path);
  if(stderr)process.stderr.write(stderr);
  const lines=stdout.trim().split(/\r?\n/);
  assert.deepEqual(lines,expected,path+' produced unexpected output');
  return {path,lines,elapsedMs:Math.round(performance.now()-start)};
}
for(let i=0;i<checks.length;i+=2){
  const pair=await Promise.allSettled(checks.slice(i,i+2).map(check));
  for(const result of pair){
    if(result.status==='rejected')throw result.reason;
    const {path,lines,elapsedMs}=result.value;
    console.log('Verified',path,elapsedMs+' ms');
    console.log(lines.join('\n'));
  }
}
