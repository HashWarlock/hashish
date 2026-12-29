// HOME alone does not isolate the OS credential store. Never inherit the
// desktop bus or allow a test to select a developer's personal keyring.
import { spawn, execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { once } from 'node:events';

export async function isolatedKeyring(t, home) {
  const runtime = join(home, 'run');
  mkdirSync(runtime, { mode: 0o700 });
  const env = {
    HOME: home, PATH: process.env.PATH, XDG_RUNTIME_DIR: runtime,
    XDG_DATA_HOME: join(home, 'data'), XDG_CONFIG_HOME: join(home, 'config'),
  };
  const bus = spawn('dbus-daemon', ['--session', '--nofork', '--nopidfile', '--print-address=1'],
    { env, stdio: ['ignore', 'pipe', 'inherit'] });
  const done = once(bus, 'close');
  t.after(async () => { bus.kill(); await done; });
  const lines = createInterface({ input: bus.stdout });
  const [address] = await Promise.race([
    once(lines, 'line'), done.then(() => { throw new Error('Private D-Bus failed to start'); }),
  ]);
  lines.close();
  if (!address.startsWith('unix:')) throw new Error('Expected a private D-Bus socket');
  env.DBUS_SESSION_BUS_ADDRESS = address;
  execFileSync('gnome-keyring-daemon', ['--unlock', '--components=secrets',
    '--control-directory', join(runtime, 'keyring')], {
    env: { ...env, LD_LIBRARY_PATH: process.env.LD_LIBRARY_PATH },
    input: randomBytes(32).toString('hex') + '\n', stdio: ['pipe', 'ignore', 'ignore'], timeout: 10000,
  });
  // --unlock can return before the daemon owns its name. Wait on the
  // private bus without activating a fallback or reading any records.
  execFileSync('gdbus', ['wait', '--session', '--timeout=5', 'org.freedesktop.secrets'], {
    env, stdio: 'ignore', timeout: 6000,
  });
  return env;
}
