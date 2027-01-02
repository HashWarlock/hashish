// Network-isolated Chromium. The inputs are V's actual replies and
// the embedded dashboard and terminal styles. No machine is connected.
window.replay = async () => {
  const check=(ok:boolean,where:string)=>{ if(!ok)throw Error(where) };
  const next=()=>new Promise<void>(done=>setTimeout(done,0));
  const rgb=(x:number)=>'rgb('+[x>>16,(x>>8)&255,x&255].join(', ')+')';
  const scope=document.querySelector('#root')!.attachShadow({mode:'open'});
  const sheet=document.createElement('style');
  sheet.textContent=css;
  const dashboard=document.createElement('div');
  dashboard.dataset.theme='paper';
  const content=document.createElement('div');
  content.style.setProperty('--term-bg','#ababab');
  dashboard.append(content);
  scope.append(sheet,dashboard);
  const root=document.documentElement;
  const native=window.matchMedia.bind(window);
  const scheme=native('(prefers-color-scheme: dark)');
  window.matchMedia=q=>q===scheme.media?scheme:native(q);
  const requests:any[]=[];
  const m=(globalThis as any).VroomTerminalRows.mount(content,themes[0].stream,undefined,(q:any)=>requests.push(q));
  const expected=[[0x161614,0xf6f5f2],[0xfaf9f4,0x10100f],[0x172f25,0xedf1e9],[0xfaf9f4,0x10100f]];
  try {
    for (let i=0;i<4;i++) {
      if(i===1) dashboard.dataset.theme='midnight';
      if(i===2) dashboard.dataset.theme='grove';
      if(i===3) {
        // Simulate a media-query transition, with new inherited values.
        dashboard.style.setProperty('--semantic-color-text-primary','#faf9f4');
        dashboard.style.setProperty('--semantic-color-background-canvas','#10100f');
        scheme.dispatchEvent(new Event('change'));
      }
      await next();
      const q=requests[i], v=themes[i];
      check(requests.length===i+1 && q.stream===v.stream && q.version===v.version,'observation '+i);
      check(q.foreground===rgb(expected[i][0]) && q.background===rgb(expected[i][1]),'cascade '+i);
      check(!m.theme({...v,stream:'different'}),'foreign display');
      check(!m.theme({...v,palette:{...v.palette,selection:'url(bad)'}}),'unsafe style');
      if(i)check(!m.theme(themes[i-1]),'stale theme');
      if(i===1) continue; // hold one reply until the next theme has arrived
      check(m.theme(v) && !m.theme(v),'apply once');
      const computed=getComputedStyle(content);
      check(computed.color===rgb(v.palette.foreground) &&
        computed.backgroundColor===rgb(v.palette.background),'applied '+i);
      const cell=document.createElement('span');
      m.rows.append(cell);
      check(getComputedStyle(cell,'::selection').backgroundColor===rgb(v.palette.selection),'selection');
    }
    root.dataset.colorScheme='light';
    await next();
    check(requests.length===5,'root watcher');
    m.retire();
    root.dataset.colorScheme='dark';
    dashboard.dataset.theme='paper';
    scheme.dispatchEvent(new Event('change'));
    await next();
    check(requests.length===5 && !m.theme(themes[3]),'retired watcher');
    check(content.style.getPropertyValue('--term-bg')==='#ababab' &&
      !content.hasAttribute('data-terminal-theme'),'restore styles');
    return requests.length;
  } finally {
    m.retire();
    window.matchMedia=native;
  }
};
