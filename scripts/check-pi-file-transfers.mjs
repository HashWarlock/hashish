// Optional integration test. Run in a separately provisioned, disposable
// apps/roam checkout. See docs/vroom/files.md for the pinned revision.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';

const suite=join(process.cwd(),'plugins/files/test/transfer.test.ts');
assert.equal(createHash('sha256').update(readFileSync(suite)).digest('hex'),
  'bbd734f45109f5bea3a4024b4b1516f39f8af09d5244a68596d5466431d5416b',
  'Expected the transfer suite from Pi 24110871cb139a4a4cfb77fcec32cc6ceb147708');
const local=createRequire(join(process.cwd(),'package.json'));
const load=specifier=>import(pathToFileURL(local.resolve(specifier)));
const {testServer}=await load('@earendil-works/pi-roam/v1/testing');
const {BACKGROUND_CONTEXT:ctx}=await load('@earendil-works/pi-roam/v1');

// Build the home page once before the original tests. The web bundle
// lives in memory in this process. Plugin cache files alone cannot warm it.
// Never rewrite the imported suite, patch fetch, or extend its deadlines.
const server=await testServer({},ctx);
try {
  const start=performance.now();
  const response=await fetch('http://127.0.0.1:'+server.port+'/',{
    signal:AbortSignal.timeout(180000),redirect:'error'
  });
  assert.equal(response.status,200);
  assert.ok((await response.text()).length>0);
  console.log('Cold home page (ms)',Math.round(performance.now()-start));
} finally {
  await server.close(ctx);
}
await import(pathToFileURL(suite));
