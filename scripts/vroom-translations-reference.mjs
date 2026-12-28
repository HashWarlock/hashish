// Evaluate the pure Chord catalog functions from a checked local revision.
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';

export async function translationReference(git,revision,projects) {
  const root=revision+':packages/chord';
  assert.equal(git('cat-file','-t',revision).trim(),'commit');
  assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
  const excerpt=(path,prefix)=>{
    const text=git('cat-file','blob',root+'/src/'+path+'.ts');
    const at=text.indexOf(prefix);
    assert.ok(at>=0,'Missing '+prefix);
    return text.slice(at);
  };
  const js=stripTypeScriptTypes([
    excerpt('contracts/names','const NAME ='),
    excerpt('surfaces/translations','export function composeTranslations('),
    excerpt('surfaces/language','export function createLanguage('),
    excerpt('surfaces/messages','export function defineMessages<'),
  ].join('\n'),{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
