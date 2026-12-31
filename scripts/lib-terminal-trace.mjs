// In check mode compare the real V output in Chromium every time.
// Fixture generation only runs the pinned reference. Tests use synthetic
// data and never open a shell, connect to a machine or read a credential.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';

export function terminalTrace(kind) {
  assert.ok(kind==='FRAMES'||kind==='UI'||kind==='COLORS'||kind==='PANE');
  const variable='HASHISH_TERMINAL_'+kind;
  if(process.argv[3]==='--write'){
    assert.ok(!process.env[variable],'Remove the supplied transcript when generating Pi fixtures');
    return null;
  }
  assert.equal(process.argv[3],'--check');
  if(process.env[variable])return JSON.parse(readFileSync(process.env[variable],'utf8'));
  const compiler=process.platform==='win32'?'.tools/v/v.exe':'.tools/v/v';
  const cc=process.env.HASHISH_CC||(process.platform==='darwin'?'clang':'gcc');
  const suite={FRAMES:'screen_frames',UI:'terminal_ui',COLORS:'terminal_palette',PANE:'pane_shell'}[kind];
  const text=execFileSync(compiler,['-cc',cc,'hashish/internal/roomterminal/'+suite+'_test.v'],{
    cwd:new URL('../',import.meta.url),encoding:'utf8',maxBuffer:4*1024*1024,
    env:{...process.env,[variable]:'1'}
  });
  const outputs=text.split(/\r?\n/).filter(s=>s.startsWith(kind+' '));
  assert.equal(outputs.length,1,'Expected exactly one V transcript for '+suite);
  return JSON.parse(outputs[0].slice(kind.length+1));
}
