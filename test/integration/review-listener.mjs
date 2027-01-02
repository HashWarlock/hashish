// Shared offline transport. The V process fixes the identity and storage root.
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {resolve} from 'node:path';
import {createInterface} from 'node:readline';

export function listener(dir,actor,executable=resolve(process.env.REVIEW_LISTENER ?? 'bin/review-listener')) {
  const proc = spawn(executable,['--listen',dir,actor],{stdio:['pipe','pipe','inherit']});
  const replies = createInterface({input:proc.stdout})[Symbol.asyncIterator]();
  const closed = once(proc,'exit');
  proc.stdin.on('error',()=>{});
  return {
    async call(cmd) {
      if (!proc.stdin.writable) throw Error('Listener offline');
      proc.stdin.write(JSON.stringify(cmd)+'\n');
      const {value,done} = await replies.next();
      if (done) throw Error('Stopped before reply');
      return JSON.parse(value);
    },
    async stop() {
      if (!proc.killed) proc.kill('SIGKILL');
      await closed;
    },
  };
}
