// Replay all callbacks in these pinned Chrome suites against VroomEntries.
// Run with the Pi checkout and --check after installing test/integration.
import assert from 'node:assert/strict';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {cp,mkdir,mkdtemp,readFile,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,relative,sep} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {host} from '../test/integration/entry-navigation-fixture.mjs';

const DESKTOP = {width:1280,height:900}, PHONE = {width:390,height:844};
const pageTools = source('test/page-tools.ts');
const helpers = ['pathTo','meOver','at'].map(name => {
  const fn = pageTools.match(new RegExp('^export (?:async )?function '+name+'\\([^]*?^\\}','m'));
  assert.ok(fn,name);
  return fn[0];
});
const routes = evaluate(helpers.join('\n'),{},'{pathTo,meOver,at}');
const traversals = evaluate(source('test/held-traversals.ts'),{},'{WITHHOLD_TRAVERSALS}');
const prefix = 'plugins/chrome/test/';
const frameSource = source('plugins/chrome/frame.tsx');
const fixture = await mkdtemp(join(tmpdir(),'vroom-frame-'));
const browser = await host({frameSource});
try {
  // Supply the frame file used by the apply test from the immutable tree.
  // Its original copy, edit, replacement and cleanup steps all run locally.
  await mkdir(join(fixture,'plugins','chrome'),{recursive:true});
  await writeFile(join(fixture,'plugins','chrome','frame.tsx'),frameSource);
  const url = pathToFileURL(join(fixture,'plugins','chrome','test','entry-scroll-apply.test.ts')).href;
  const tools = source('test/transcript-page.ts').match(/^export async function beforeLoad\([^]*?^\}/m);
  const imports = {...routes,...traversals,DESKTOP,PHONE,assert,BROWSER_SKIP:false,
    chromePage:browser.chromePage,chromePlugin:{id:name => 'pi.chrome.'+name},
    ...evaluate(tools[0],{},'{beforeLoad}'),
    context:{},owner:'anna',thingsStore:async host => host,openPage:browser.openPage,
    tmpdir,join,relative,sep,fileURLToPath,cp,mkdtemp,readFile,writeFile,rm,modOf:async () => 2,
    pluginFile:(root,name,file) => {
      assert.equal(name,'swap-pane');
      assert.equal(file,'web.tsx');
      return join(root,file);
    },
    recordFrames:page => page.browser.call('Page.addScriptToEvaluateOnNewDocument',{
      source:'window.frameLog = []; addEventListener("frame",e => window.frameLog.push(e.detail));',
    }),
    gateFrames:page => page.browser.evaluate('hold()'),
    gatedFrames:page => page.browser.wait('document.documentElement.dataset.gated === "1"'),
    releaseFrames:page => page.browser.evaluate('release()'),
    floodHeld:page => page.browser.evaluate('evict()'),
  };
  const tall = evaluate(source(prefix+'tall-page.ts'),imports,
    '{MAIN,LOOKS,PLUGINS,tall,settingsOf,backTo,drawn,LISTENING,go,goTo,redirectTo,position,'+
    'scroll,rowsAtMount,SETTINGS_DRAWN,grow,tallPage}');
  let total = 0;
  for (const [suite,count] of Object.entries({
    scrollers:2,'scrollers-swap':4,'scroll-apply':2,focus:11,'focus-handoff':3,replace:10,'modal-route':4,
    loading:2,restore:6,'restore-moves':2,'restore-yields':7,scroll:15,
  })) {
    const cases = [];
    const ts = source(prefix+'entry-'+suite+'.test.ts');
    evaluate(ts.replace('import.meta.url',JSON.stringify(url)),{...imports,...tall,
      describe:(_,options,run) => {assert.equal(options.skip,false);run()},
      it:(name,...args) => cases.push({name,run:args.at(-1)}),
    });
    assert.equal(cases.length,count,suite);
    for (const {name,run} of cases) {
      try { await run() }
      catch (error) { throw new Error(suite+' / '+name,{cause:error}) }
      ++total;
    }
    console.log('entry-'+suite,count,'passed');
  }
  console.log(total,'original entry navigation callbacks passed');
} finally {
  await browser.close();
  await rm(fixture,{recursive:true,force:true});
}
