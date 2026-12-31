// Use the immutable Roam source and its original libghostty-vt binary.
// Only the test runner and its file URL are supplied by this driver.
import assert from 'node:assert/strict';
import {evaluate,save} from './lib-pinned-roam.mjs';
import {source,blob,load} from './vroom-terminal-reference.mjs';

const space=evaluate(source('color-space'),{},
  '({rgbToOklch,oklchToRgb,okhslToRgb,rgbToOkhsl,oklabToOkhslLightness})');
const levels=evaluate(source('color-levels'),{},
  '({FAMILIES,LEVELS,levelTarget,relaxedTarget,bellWeight,saturationCurve,wcagContrast,TEXT_MINIMUM_WCAG_CONTRAST})');
const palette=evaluate(source('terminal-palette'),{...space,...levels},
  '({terminalScheme,terminalPalette,rgbOf,numberOf,solved})');
const {colorNumber}=evaluate(source('terminal-theme'),{...space,...palette},'({colorNumber})');
const bindings=await load(source('ghostty'));
const wasm=blob('vendor/ghostty/ghostty-vt.wasm');
const gt=await bindings.Ghostty.load(wasm);

const frames=[],suites=[],inputs=new Set();
const ghostty={terminal(options){
  const vt=gt.terminal(options);
  const series=[];
  frames.push({cols:options.cols,rows:options.rows,series});
  return {
    write:bytes=>vt.write(bytes),
    free:()=>vt.free(),
    frame(full=false){
      const frame=vt.frame(full);
      series.push({full:full||series.length===0,changed:frame.changed.map(row=>({
        y:row.y,wrapped:!!row.wrapped,cells:row.cells.map(({text,width,fg,bg,flags})=>({text,width,fg,bg,flags}))
      }))});
      return frame;
    }
  };
}};
for(const [name,count] of [['color-levels',5],['color-space',3],['terminal-palette',17],['terminal-theme',6],['ghostty',4]]){
  const jobs=[];
  const code=source('test/'+name+'.test')
    .replace(/^const ghostty = await Ghostty\.load\(.*;$/m,'')
    .replaceAll('import.meta.url','"file:///test/terminal-palette.test.ts"');
  evaluate(code,{assert,...bindings,...space,...levels,...palette,ghostty,
    colorNumber:s=>{inputs.add(s);return colorNumber(s)},
    describe:(_,run)=>run(),it:(title,run)=>jobs.push({title,run}),
    readFile:async url=>{assert.equal(url.href,'file:///vendor/ghostty/ghostty-vt.wasm');return wasm}
  });
  assert.equal(jobs.length,count,name);
  for(const {run} of jobs){
    const clean=[];
    try{await run({after:f=>clean.push(f)})}finally{for(const f of clean.reverse())await f()}
  }
  suites.push({name,count});
}
assert.equal(frames.length,4);
for(const s of ['rgb(100% 50% 0%)','color(srgb 0.25 50% 1 / 0.7)','rgba(255 0 127.5 / 0.5)',
  'oklab(60% -10% 18%)','oklch(75% 85% 316deg / 0.4)','oklch(0.7 0.45 -60)','oklch(0.85 1.7e-7 none)',
  'rgb(-6 999 1e2)','  rgb(222, 175, 45)  ','invalid','color(display-p3 1 1 1)',''])inputs.add(s);
const css=[...inputs].map(text=>({text,value:colorNumber(text)}));
const families=Object.entries(levels.FAMILIES).map(([name,{hue,saturation:{min,max},slot}])=>({name,hue,min,max,slot}));
const curves=[];
for(const [i,level] of Object.keys(levels.LEVELS).entries())for(const scheme of ['dark','light']){
  const {reachable:[lo,hi]}=levels.LEVELS[level][scheme];
  for(const l of [0,lo,0.2,0.5,0.9,hi,1]){
    const values=[0,0.25,1,1.5,2].map(t=>levels.relaxedTarget(level,scheme,l,t)??-1);
    curves.push({index:i,dark:scheme==='dark',l,values});
  }
}
const pairs=[[0x111111,0xeae6e3],[0xf6f6f6,0x141a17],[0x222222,0xffffff],[0,0],[0xffffff,0xffffff],
  [0xe3b43e,0x141619],[0x141619,0xe3b43e],[0xe6e6e6,0x141414],[0x777777,0x787878],
  [0x123456,0xcad0f0],[0x999999,0x151515],[0x806dcc,0x123456],[0x2c3c4c,0x222222]];
for(const gray of [16,32,64,96,112,116,117,118,119,120,121,127,128,148,162,189,216,250]){
  for(const fg of [0x111111,0xf6f6f6,gray*65793])pairs.push([fg,gray*65793]);
}
const pages=pairs.map(([fg,bg])=>{
  const colors=palette.terminalPalette({foreground:fg,background:bg});
  const {relaxation}=palette.solved(palette.rgbOf(bg),colors.scheme);
  const contrast=[bg,colors.selection].map(on=>levels.wcagContrast(palette.rgbOf(on),palette.rgbOf(colors.foreground)));
  return {fg,bg,colors,relaxation,contrast};
});
const hsl=[],lch=[],inverse=[];
for(const h of [0,20,82.36,158.68,202.43,231.49,295,-65,410]){
  for(const [s,l] of [[0,0],[0.76,0.3],[0.92,0.5],[0.6,0.8],[1,0.65],[0.08,0.1],[0.8,0.9],[1,1]])
    hsl.push({h,s,l,value:palette.numberOf(space.okhslToRgb(h,s,l))});
  for(const [l,c] of [[0,0.4],[0.7,0.6],[0.8,0.1],[1,0.3]])
    lch.push({h,l,c,value:palette.numberOf(space.oklchToRgb({l,c,h}))});
}
for(const rgb of [0,0xffffff,0x777777,0x141a17,0xeae6e3,0x55a1c7,0xec656b,0x123456,0xe3b43e,
  0x00ff00,0xff0000,0x0000ff,0x010203,0xc0ffee,0xf6f6f6]){
  const {h,s,l}=space.rgbToOkhsl(palette.rgbOf(rgb)),other=space.rgbToOklch(palette.rgbOf(rgb));
  inverse.push({rgb,h,s,l,lab:other.l,c:other.c,angle:other.h});
}
save('internal/roomterminal/testdata/pi-terminal-colors.json',{suites,families,curves,hsl,lch,inverse,css,pages,frames});
console.log('PASS Pi',suites.reduce((n,t)=>n+t.count,0),'tests,',pages.length,'palettes,',curves.length,
  'curve samples,',css.length,'CSS values,',frames.length,'libghostty-vt sequences');

if (process.argv[3]==='--check') {
  const {terminalTrace}=await import('./lib-terminal-trace.mjs');
  const {renderCases}=await import('./lib-pinned-react.mjs');
  const {readFileSync}=await import('node:fs');
  const {palettes,themes}=terminalTrace('COLORS');
  assert.equal(palettes.length,pages.length);
  const corrected=[];
  for (const [i,actual] of palettes.entries()) {
    const before=pages[i].colors;
    assert.equal(actual.background,before.background);
    assert.equal(actual.scheme,before.scheme);
    assert.deepEqual(actual.ansi,before.ansi);
    assert.equal(actual.cursor,actual.foreground);
    if (pages[i].contrast.some(n=>n<4.5)) corrected.push(i);
    else assert.deepEqual(actual,before);
    for (const base of [actual.background,actual.selection])
      assert.ok(levels.wcagContrast(palette.rgbOf(actual.foreground),palette.rgbOf(base))>=4.5);
  }
  assert.equal(corrected.length,4);
  // Drive the real emulator with V's colors, then ask it to report
  // every base slot, the default foreground and the background.
  const hex=x=>x.toString(16).padStart(2,'0').repeat(2);
  const channels=x=>[x>>16,(x>>8)&255,x&255].map(hex).join('/');
  let queries=0;
  for (const actual of [palettes[0],palettes[1],palettes[5],...corrected.map(i=>palettes[i])]) {
    const replies=[];
    const vt=gt.terminal({cols:20,rows:2,scrollback:10,onReply:b=>replies.push(Buffer.from(b).toString())});
    try {
      vt.setColors({...actual,palette:actual.ansi});
      const expected=[];
      const ask=(op,x)=>{
        expected.push('\x1b]'+op+';rgb:'+channels(x)+'\x07');
        vt.write(Buffer.from('\x1b]'+op+';?\x07'));
      };
      for (const [i,color] of actual.ansi.entries()) {
        vt.write(Buffer.from('\x1b['+(i<8?30+i:90+i-8)+'mX'));
        ask('4;'+i,color);
      }
      ask('10',actual.foreground);
      ask('11',actual.background);
      assert.deepEqual(vt.frame(true).changed[0].cells.slice(0,16).map(c=>c.fg),actual.ansi);
      assert.deepEqual(replies,expected);
      queries+=replies.length;
    } finally { vt.free() }
  }
  const local=name=>readFileSync(new URL('../hashish/internal/canvas/'+name,import.meta.url),'utf8');
  const changes=await renderCases('pi-terminal-colors.tsx',[
    local('terminal.js'),
    'const css='+JSON.stringify(local('dashboard.css')+'\n'+local('terminal.css'))+';',
    'const themes='+JSON.stringify(themes).replaceAll('<','\\u003c')+';'
  ].join('\n'));
  console.log('PASS V palettes,',corrected.length,'contrast corrections,',queries,
    'Ghostty OSC replies,',changes,'Chromium theme observations and retirement');
}
