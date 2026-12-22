// Assemble a candidate policy offline. No worker runs here, and the operator
// must still verify the binaries, assign principals and approve the review.
import { createHash } from 'node:crypto';
import { cpSync, lstatSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const install = process.env.HASHISH_EXTENSIONS_DIR;
if (process.argv.length !== 3 || !process.argv[2] || !install || !isAbsolute(install)) {
  throw new Error('Set HASHISH_EXTENSIONS_DIR to the absolute worker directory and run node examples/extensions/prepare.mjs <new-output-directory>');
}
if (!lstatSync(install).isDirectory()) throw new Error('Expected a regular worker directory');

const root = resolve(process.argv[2]);
const source = path => fileURLToPath(new URL(path, import.meta.url));
const read = path => JSON.parse(readFileSync(source(path), 'utf8'));
const policy = read('../harness/dispatch.json');
const { extensions, skills } = read('custom-skill/registry.json');
for (const [name, descriptor] of Object.entries(extensions)) {
  if (!/^ext\.[a-z][a-z0-9_-]{0,47}$/.test(name)) throw new Error('Invalid extension name');
  const worker = join(install, name + (process.platform === 'win32' ? '.exe' : ''));
  const info = lstatSync(worker);
  if (!info.isFile() || !info.size || info.size > 64 * 1024 * 1024) {
    throw new Error('Expected a regular worker file up to 64 MiB for ' + name);
  }
  descriptor.digest = 'sha256:' + createHash('sha256').update(readFileSync(worker)).digest('hex');
}

policy.principals = {};
policy.extensions = extensions;
policy.tools.push(...Object.keys(extensions), 'catalog.review');
policy.toolchains.push('extension-v1');
Object.assign(policy.agents, read('custom-agent/agents.json'));
Object.assign(policy.skills, skills);
const workflows = ['triage', 'dispatch'];
for (const name of workflows) {
  policy.workflows[name] = read('custom-workflow-node/' + name + '.json');
  policy.securityPacks.push('local:' + name);
}

// Only the local feed can request reconciliation here. There is no database
// backend, Node driver grant or publication skill in this policy.
const local = policy.directives.find(rule => rule.id === 'local');
local.statement = 'Allow local feed review and block publication.';
local.deny = local.deny.filter(tool => tool !== 'catalog.review');

// Exclusive creation prevents overwriting another product or its policy.
mkdirSync(root, { mode: 0o700 });
cpSync(source('../dispatch'), root, {
  recursive: true,
  filter: path => basename(path) !== '.hashstack',
});
const packs = join(root, 'security', 'packs');
mkdirSync(packs, { recursive: true });
for (const name of workflows) {
  cpSync(source('custom-security-standard/' + name + '.json'), join(packs, name + '.json'), {
    force: false, errorOnExist: true,
  });
}
writeFileSync(join(root, 'harness.json'), JSON.stringify(policy, null, 2) + '\n', {
  flag: 'wx', mode: 0o600,
});
console.log('Prepared an unapproved Dispatch product in ' + root);
