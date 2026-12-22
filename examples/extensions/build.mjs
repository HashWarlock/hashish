// Build example workers in a new, private directory. This never edits a
// product, runs a worker or approves a registry.
import { execFileSync } from 'node:child_process';
import { chmodSync, mkdirSync } from 'node:fs';
import { isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const install = process.env.HASHISH_EXTENSIONS_DIR;
if (!install || !isAbsolute(install)) {
  throw new Error('Set HASHISH_EXTENSIONS_DIR to a new absolute worker directory');
}
const cwd = fileURLToPath(new URL('../../', import.meta.url));
const suffix = process.platform === 'win32' ? '.exe' : '';
const cc = process.platform === 'darwin' ? 'clang' : 'gcc';
const compiler = join(cwd, '.tools', 'v', 'v' + suffix);
mkdirSync(install, { mode: 0o700 });
for (const [name, source] of [
  ['score', 'custom-tool'], ['routing', 'new-domain'],
  ['feed', 'custom-connector'], ['summary', 'custom-telemetry-exporter'],
]) {
  const target = join(install, 'ext.' + name + suffix);
  execFileSync(compiler, ['-cc', cc, '-o', target, 'examples/extensions/' + source],
    { cwd, stdio: 'inherit' });
  if (!suffix) chmodSync(target, 0o700);
}
