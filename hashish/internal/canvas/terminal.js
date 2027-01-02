'use strict';

// Browser boundary for ScreenPaint from the local V renderer. The
// authorized host owns the stream and retires it on loss of access.
// This adapter accepts no URLs, terminal commands or HTML fragments.
globalThis.VroomTerminalRows = (() => {
  const owners = new WeakMap();
  const allowed = new Set(['color','background','width','opacity','font-style','font-weight','text-decoration']);
  const px = value => String(value) + 'px';

  function spanOf(box) {
    if (!['','cell','cell block'].includes(box.class_name) || typeof box.text !== 'string')
      throw new TypeError('Invalid terminal span');
    const span = document.createElement('span');
    span.textContent = box.text;
    span.className = box.class_name;
    for (const [key,value] of Object.entries(box.styles)) {
      // Emit only the renderer's fixed CSS vocabulary. No references
      // to resources, escapes or user-supplied custom properties.
      if (!allowed.has(key) || typeof value !== 'string' ||
          !/^[a-zA-Z0-9#%.,() *\/-]+$/.test(value) ||
          /(?:url|image|element|paint)\s*\(/i.test(value) ||
          /var\((?!--(?:term-fg|term-bg|cell-height)\))/i.test(value))
        throw new TypeError('Invalid terminal style');
      span.style.setProperty(key,value);
    }
    return span;
  }

  function mount(content,stream,onCursor = () => {},requestTheme) {
    if (!(content instanceof HTMLElement) || typeof stream !== 'string' || !stream)
      throw new TypeError('Missing terminal display');
    owners.get(content)?.retire();
    const rows = document.createElement('div');
    const cursor = document.createElement('div');
    const scroll = document.createElement('div');
    content.classList.add('vroom-terminal-surface');
    rows.className = 'vroom-terminal-rows';
    cursor.className = 'vroom-terminal-cursor';
    scroll.className = 'vroom-terminal-scroll';
    cursor.hidden = scroll.hidden = true;
    content.replaceChildren(rows,cursor,scroll);
    let sequence = 0;
    // Only the browser can resolve inherited properties and follow
    // OS changes. V owns conversion, contrast and the palette.
    let requested = 0, applied = 0, unwatch;
    const fields = ['--term-fg','--term-bg','--term-selection'];
    const saved = fields.map(key => [key,content.style.getPropertyValue(key),content.style.getPropertyPriority(key)]);
    function observe() {
      if (owners.get(content) !== handle || !content.isConnected) return;
      const probe = document.createElement('span');
      probe.hidden = true;
      probe.style.color = 'var(--semantic-color-text-primary,var(--ink,#14130f))';
      probe.style.backgroundColor = 'var(--semantic-color-background-canvas,var(--paper,var(--bg,#fff)))';
      content.append(probe);
      const style = getComputedStyle(probe);
      const foreground = style.color, background = style.backgroundColor;
      probe.remove();
      requestTheme({stream,version:++requested,foreground,background});
    }
    function watch() {
      const scheme = matchMedia('(prefers-color-scheme: dark)');
      const root = new MutationObserver(observe);
      // Include the theme container inside a dashboard shadow root.
      for (let el=content; el; el=el.parentElement || el.getRootNode().host)
        root.observe(el,{attributes:true,attributeFilter:['data-color-scheme','data-theme']});
      scheme.addEventListener('change',observe);
      unwatch = () => {
        root.disconnect();
        scheme.removeEventListener('change',observe);
      };
      queueMicrotask(observe);
    }
    function theme(update) {
      if (owners.get(content)!==handle || !update || update.stream!==stream ||
          update.version!==requested || requested<=applied) return false;
      const p = update.palette;
      if (!p) return false;
      const values = [p.foreground,p.background,p.selection];
      if (values.some(x => !Number.isInteger(x) || x<0 || x>0xffffff)) return false;
      for (const [i,key] of fields.entries())
        content.style.setProperty(key,'#'+values[i].toString(16).padStart(6,'0'));
      content.setAttribute('data-terminal-theme','');
      applied = requested;
      return true;
    }

    function retire() {
      if (owners.get(content) !== handle) return;
      owners.delete(content);
      unwatch?.();
      if (applied) {
        content.removeAttribute('data-terminal-theme');
        for (const [key,value,priority] of saved) content.style.setProperty(key,value,priority);
      }
      rows.replaceChildren();
      content.replaceChildren();
      content.classList.remove('vroom-terminal-surface');
      for (const key of ['--cell-width','--cell-height','--term-scale']) content.style.removeProperty(key);
    }
    function paint(frame) {
      if (owners.get(content) !== handle || frame.stream !== stream || frame.deferred ||
          frame.base !== sequence || !Number.isSafeInteger(frame.sequence) || frame.sequence <= sequence)
        return false;
      if (!Number.isInteger(frame.rows) || frame.rows < 1 || frame.rows > 1000)
        throw new TypeError('Invalid terminal dimensions');
      const updates = frame.patches.map(p => {
        if (!Number.isInteger(p.y) || p.y < 0 || p.y >= frame.rows)
          throw new TypeError('Invalid terminal row');
        return {y:p.y,wrapped:p.wrapped,spans:p.replace ? p.spans.map(spanOf) : null};
      });
      while (rows.children.length < frame.rows) rows.append(document.createElement('div'));
      while (rows.children.length > frame.rows) rows.lastElementChild.remove();
      for (const update of updates) {
        const row = rows.children[update.y];
        if (update.spans) row.replaceChildren(...update.spans);
        row.toggleAttribute('data-wrapped',update.wrapped);
      }
      content.style.setProperty('--cell-width',px(frame.cell_width));
      content.style.setProperty('--cell-height',px(frame.cell_height));
      content.style.setProperty('--term-scale',String(frame.scale));
      rows.style.inlineSize = frame.inline_width ? px(frame.inline_width) : '';
      scroll.hidden = !frame.scrolling;
      scroll.style.top = px(frame.scroll_top);
      scroll.style.height = px(frame.scroll_height);
      cursor.hidden = !frame.cursor.visible;
      cursor.dataset.style = frame.cursor.style;
      cursor.style.setProperty('--cursor',frame.cursor_color);
      cursor.style.transform = 'translate(' + px(frame.cursor.x * frame.cell_width) + ',' +
        px(frame.cursor.y * frame.cell_height) + ')';
      sequence = frame.sequence;
      if (frame.cursor.visible) onCursor(frame.left,frame.top);
      return true;
    }
    const handle = Object.freeze({rows,paint,theme,retire});
    owners.set(content,handle);
    if (typeof requestTheme === "function") watch();
    return handle;
  }
  return Object.freeze({mount});
})();

// The browser manages focus and events. V supplies the complete view
// and decides whether an action is available. Hosts recheck permission
// when handling each event, including an answer to a pending question.
globalThis.VroomTerminalUI = (() => {
  const mounts = new WeakMap();
  function node(tag, text) {
    const element = document.createElement(tag);
    if (text !== undefined) element.textContent = text;
    return element;
  }
  function mount(host, deliver, options = {}) {
    if (!(host instanceof HTMLElement) || typeof deliver !== 'function')
      throw new TypeError('Missing terminal host');
    mounts.get(host)?.retire();
    host.classList.add("vroom-terminal-controls");
    let current;
    function start() {
      current?.abort();
      current = new AbortController();
      host.replaceChildren();
      return {signal: current.signal};
    }
    function retire() {
      if (mounts.get(host) !== api) return;
      mounts.delete(host);
      host.classList.remove("vroom-terminal-controls");
      current?.abort();
      host.replaceChildren();
    }
    function button(text, action, opts) {
      const b = node('button', text);
      b.type = 'button';
      b.addEventListener('click', action, opts);
      return b;
    }
    function card(view) {
      if (mounts.get(host) !== api) return;
      const opts = start();
      host.append(node('code', view.verb));
      if (view.status) host.append(node('strong', view.status));
      if (view.body) host.append(node('pre', view.body));
      if (!view.terminal) return;
      const open = () => deliver('open', view.terminal);
      const action = button('↗', open, opts);
      action.setAttribute('aria-label', view.label);
      const hint = node('span', view.label);
      hint.setAttribute('role', 'tooltip');
      hint.hidden = true;
      const hide = () => { hint.hidden = true; };
      action.addEventListener('focus', () => { hint.hidden = false; }, opts);
      action.addEventListener('blur', hide, opts);
      action.addEventListener('keydown', e => {
        if (e.key === 'Escape' && !hint.hidden) {
          e.stopPropagation();
          hide();
        }
      }, opts);
      host.append(button(view.title, open, opts), node('span', view.description), action, hint);
    }
    function commands(menu) {
      if (mounts.get(host) !== api) return;
      const opts = start();
      for (const item of menu) {
        const send = () => deliver('command', item.id);
        const b = button(item.title, send, opts);
        if (item.key === 'mod+shift+t') {
          b.setAttribute('aria-keyshortcuts', (options.mac ? 'Meta' : 'Control') + '+Shift+T');
          host.addEventListener('keydown', e => {
            if (e.defaultPrevented || e.isComposing || e.repeat || e.altKey || !e.shiftKey ||
                (options.mac ? !e.metaKey || e.ctrlKey : !e.ctrlKey || e.metaKey) ||
                e.key.toLowerCase() !== 't') return;
            e.preventDefault();
            e.stopPropagation();
            send();
          }, opts);
        }
        host.append(b);
      }
    }
    function settings(view) {
      if (mounts.get(host) !== api) return;
      const previous = host.querySelector('[role="group"]')?.dataset.row;
      const opts = start();
      if (view.empty) host.append(node('h3', view.heading), node('p', view.empty));
      let group, focus;
      for (const item of view.items) {
        if (group !== item.group) {
          group = item.group;
          host.append(node('h3', group === 'session' ? view.sessions : view.lost));
        }
        const row = node('section');
        row.append(node('strong', item.name));
        if (item.session) row.append(button(item.label, () => deliver('session', item.session), opts));
        else if (item.label) row.append(node('span', item.label));
        const state = node('span', item.state);
        if (item.full) state.title = item.full;
        row.append(state);
        if (item.kill) {
          const trigger = button(view.action, () => deliver('ask', item.id), opts);
          trigger.setAttribute('aria-label', item.kill);
          row.append(trigger);
          if (item.id === previous) focus = trigger;
          if (view.ticket && item.id === view.asking) {
            const ask = node('div');
            ask.dataset.row = item.id;
            ask.setAttribute('role', 'group');
            ask.setAttribute('aria-label', view.title);
            const cancel = () => deliver('cancel', item.id);
            focus = button(options.cancel || 'Cancel', cancel, opts);
            const accept = button(view.action, () => deliver('confirm', view.ticket), opts);
            ask.append(node('strong', view.title), node('p', view.explanation), focus, accept);
            ask.addEventListener('keydown', e => {
              if (e.key === 'Escape') { e.stopPropagation(); cancel(); }
            }, opts);
            row.append(ask);
          }
        }
        host.append(row);
      }
      focus?.focus();
    }
    const api = Object.freeze({card, commands, settings, retire});
    mounts.set(host, api);
    return api;
  }
  return Object.freeze({mount});
})();

// Browser boundary for the V PaneShell. A host supplies one signed-in
// pane, routes events to that shell and authorizes every action again.
// The local input callback is synchronous so the page can keep shortcuts.
globalThis.VroomTerminalPane = (() => {
  const owners = new WeakMap();
  function element(tag, marker, value = '') {
    const el = document.createElement(tag);
    if (marker) el.setAttribute('data-' + marker, value);
    if (tag === 'button') el.type = 'button';
    return el;
  }
  function text(el,value) {
    if (el.textContent !== value) el.textContent = value;
  }
  function mount(root,session,host) {
    if (!(root instanceof HTMLElement) || !session || typeof host.action !== 'function')
      throw new TypeError('Missing terminal pane host');
    owners.get(root)?.retire();
    const pane = element('section','terminals-pane'), work = element('div','terminals-work');
    const main = element('div','terminals-body'), note = element('div'), status = element('span','terminals-state');
    const footer = element('footer'), list = element('nav'), switcher = element('button');
    const split = element('div','terminals-splitter'), actions = element('div'), items = element('div');
    note.setAttribute('role','alert');
    main.className = 'main';
    status.setAttribute('role','status');
    split.setAttribute('role','separator');
    split.tabIndex = 0;
    split.setAttribute('aria-orientation','vertical');
    list.append(actions,items);
    work.append(main);
    pane.append(work,footer);
    root.replaceChildren(pane);
    const rows = new Map();
    let model, surface, terminal, area, field, menuOpen = false, pointer;
    const live = () => owners.get(root) === handle;
    const send = (kind,data={}) => {
      if (live() && model) return host.action({kind,session,stream:model.stream,revision:model.revision,...data});
    };
    function button(label,marker,id,kind) {
      const b = element('button',marker,id);
      text(b,label);
      b.onclick = () => {
        if (!pane.contains(b)) return;
        if (model.narrow) toggle(false);
        send(kind,{terminal:id});
      };
      return b;
    }
    function toggle(open) {
      menuOpen = open;
      list.hidden = model.narrow && !open && !!model.shown;
      switcher.setAttribute('aria-expanded',String(open));
    }
    switcher.onclick = () => toggle(!menuOpen);
    list.onkeydown = e => {
      if (menuOpen && e.key === 'Escape') { toggle(false); switcher.focus(); e.preventDefault(); }
    };
    function arrange(m) {
      const mobile = m.narrow && !!m.shown;
      switcher.remove();
      split.remove();
      list.remove();
      list.removeAttribute('data-terminals-menu');
      list.removeAttribute('data-terminals-list');
      if (mobile) {
        pane.prepend(switcher);
        switcher.after(list);
        list.setAttribute('data-terminals-menu','');
      } else {
        work.append(split,list);
        list.setAttribute('data-terminals-list','');
      }
      toggle(false);
    }
    function updateRows(m) {
      const current = m.rows.find(row=>row.terminal===m.shown);
      if (m.narrow && current) {
        switcher.setAttribute('data-terminals-switcher',m.shown);
        text(switcher,current.label);
      }
      const seen = new Set();
      for (let i=0;i<m.rows.length;i++) {
        const row = m.rows[i], id = row.terminal;
        seen.add(id);
        let entry = rows.get(id);
        if (!entry) {
          const line = element('div','terminals-item',id);
          const select = button(row.label,'terminals-select',id,'show');
          select.className = 'rowLabel';
          line.append(select);
          entry = {line,select};
          rows.set(id,entry);
        }
        const {line,select} = entry;
        if (items.children[i] !== line) items.insertBefore(line,items.children[i] || null);
        text(select,row.label);
        if (row.unseen !== entry.unseen || row.label !== entry.label) {
          line.toggleAttribute('data-terminals-unseen',row.unseen);
          select.setAttribute('aria-label',row.label+(row.unseen?', '+m.words.unseen:''));
        }
        if (entry.current !== (id === m.shown)) select.setAttribute('aria-current',String(id === m.shown));
        line.toggleAttribute('data-terminals-ended',row.ended);
        const close = m.narrow ? '' : row.close;
        if (entry.close !== close) {
          entry.kill?.remove();
          if (close) {
            entry.kill = button('×','terminals-kill',id,'close');
            entry.kill.setAttribute('aria-label',close);
            line.append(entry.kill);
          }
        }
        Object.assign(entry,{current:id===m.shown,unseen:row.unseen,label:row.label,close});
      }
      for (const [id,entry] of rows) if (!seen.has(id)) { entry.line.remove(); rows.delete(id); }
      const signature = JSON.stringify([m.may_open,m.other,m.narrow,current?.terminal,current?.close,m.rows.length===0]);
      if (signature !== actions.dataset.options) {
        actions.replaceChildren();
        actions.dataset.options = signature;
        if (m.may_open) actions.append(button(m.words.newTerminal,'terminals-new','','open'));
        if (m.other.length) actions.append(button(m.words.newTerminalOn,'terminals-new-on','','choose'));
        if (m.narrow && current?.close) actions.append(button(current.close,'terminals-kill',m.shown,'close'));
        if (!m.rows.length) {
          const empty = element('span','terminals-none');
          text(empty,m.words.noTerminals);
          actions.append(empty);
        }
      }
    }
    function inputFor(m,e) {
      if (!live() || !m.stream || m.stream !== model.stream || !model.input) return;
      const result = host.input?.(m.stream,e);
      if (e.kind!=='modifiers' && (result?.handled || result?.sent))
        terminal?.querySelector('[aria-pressed=true]')?.setAttribute('aria-pressed','false');
      if (result?.clear && model.stream===m.stream) field.value = '';
      return result;
    }
    function bind(m) {
      // Preserve the final screen and the row sequence on a phone
      // layout change or an exit that keeps the same stream.
      const preserve = surface && area?.dataset.stream===m.stream;
      const retained = preserve ? area.firstElementChild : null;
      const renderer = preserve ? surface : null;
      if (!preserve) surface?.retire();
      surface = terminal = field = area = undefined;
      main.replaceChildren(note);
      if (!m.shown || m.state === 'waiting') {
        if (!m.shown) {
          const empty = element('span','terminals-empty');
          text(empty,m.words.empty);
          main.append(empty);
        }
        return;
      }
      terminal = element('div','terminal',m.shown);
      area = element('div','terminals-area');
      area.dataset.stream = m.stream;
      const content = retained || element('div','terminal-screen');
      field = element('textarea','terminal-input');
      field.setAttribute('aria-label',m.words.input);
      field.autocapitalize = field.autocomplete = 'off';
      field.spellcheck = false;
      field.readOnly = !m.input;
      if (!m.input) field.tabIndex = -1;
      area.append(content,field);
      terminal.append(area);
      main.append(terminal);
      if (m.stream) surface = renderer || VroomTerminalRows.mount(content,m.stream,host.cursor,host.theme);
      if (retained && content.style.inlineSize) area.toggleAttribute('data-pans',true);
      if (m.state === 'failed') {
        const alert = element('div');
        alert.setAttribute('role','alert');
        text(alert,m.status);
        terminal.append(alert);
      }
      if (!m.input) return;
      const source = field;
      const edit = (kind,event,extra={}) => {
        if (field!==source || !live()) return;
        const result = inputFor(m,{kind,value:field.value,start:field.selectionStart,end:field.selectionEnd,...extra});
        if (result?.handled) { event.preventDefault(); event.stopPropagation(); }
      };
      field.onkeydown = e => edit('keydown',e,{key:e.key,code:e.code,key_code:e.keyCode,
        ctrl:e.ctrlKey,alt:e.altKey,meta:e.metaKey,shift:e.shiftKey,composing:e.isComposing,
        apple:/Mac|iPhone|iPad/.test(navigator.platform),command:!!host.takes?.(e)});
      field.onpaste = e => edit('paste',e,{value:e.clipboardData.getData('text/plain')});
      field.onbeforeinput = e => edit('beforeinput',e,{input_type:e.inputType});
      for (const kind of ['focus','input','compositionstart','compositionend'])
        field.addEventListener(kind,e=>edit(kind,e));
      area.onclick = () => {
        if (live() && source===field && m.stream===model.stream && window.getSelection()?.isCollapsed) field.focus({preventScroll:true});
      };
      if (m.keys) {
        const keys = element('div','terminal-keys');
        keys.setAttribute('role','group');
        keys.setAttribute('aria-label',m.words.keys);
        for (const [name,key] of [['ctrl','Control'],['esc','Escape'],['tabKey','Tab'],
            ['left','ArrowLeft'],['up','ArrowUp'],['down','ArrowDown'],['right','ArrowRight']]) {
          const b = element('button');
          text(b,m.words[name]);
          b.onpointerdown = e=>e.preventDefault();
          b.onclick = () => {
            if (!pane.contains(b)) return;
            if (name === 'ctrl') {
              const ctrl = b.getAttribute('aria-pressed')!=='true';
              b.setAttribute('aria-pressed',String(ctrl));
              inputFor(m,{kind:'modifiers',ctrl});
            } else inputFor(m,{kind:'keydown',key,code:key});
          };
          keys.append(b);
        }
        terminal.append(keys);
      }
    }
    function update(m) {
      if (!live() || !m || m.session !== session || !Number.isSafeInteger(m.revision) ||
          m.revision <= (model?.revision||0)) return false;
      const old = model;
      model = m;
      pane.toggleAttribute('data-narrow',m.narrow);
      if (old?.narrow!==m.narrow || !!old?.shown!==!!m.shown) arrange(m);
      if (m.shown!==old?.shown) toggle(false);
      split.setAttribute('aria-label',m.words.resizeList);
      list.setAttribute('aria-label',m.words.terminals);
      text(note,m.note);
      note.hidden = !m.note;
      updateRows(m);
      if (!old || old.stream!==m.stream || old.shown!==m.shown || old.input!==m.input ||
          old.keys!==m.keys || (!m.stream && old.state!==m.state)) bind(m);
      if (terminal && (old?.state!==m.state || !terminal.hasAttribute('data-terminal-state')))
        terminal.setAttribute('data-terminal-state',m.state);
      if (old?.shown!==m.shown || old?.watching!==m.watching || old?.again!==m.again) {
        footer.replaceChildren();
        footer.removeAttribute('data-terminals-footer');
        if (m.shown) {
          footer.setAttribute('data-terminals-footer',m.shown);
          footer.append(status);
          if (m.watching) {
            const watch = element('span','terminals-watching');
            text(watch,m.watching);
            watch.title = m.words.watchingWhy;
            footer.append(watch);
          }
          if (m.again) footer.append(button(m.words.startAgain,'terminals-again',m.shown,'again'));
        }
      }
      text(status,m.status);
      return true;
    }
    function measure() {
      if (!live() || !split.isConnected) return;
      const range = host.range?.(list.offsetWidth,work.clientWidth);
      if (range) for (const key of ['min','max','now'])
        split.setAttribute('aria-value'+key,String(range[key]));
    }
    const observer = new ResizeObserver(measure);
    observer.observe(work);
    observer.observe(list);
    function resize(kind,e) {
      if (!live() || !split.isConnected) return;
      const width = host.split?.({kind,key:e.key,measured:list.offsetWidth,pointer:e.pointerId,
        button:e.button,x:Math.round(e.clientX||0)});
      if (Number.isInteger(width) && width>=0) {
        list.style.setProperty('--list-width',width+'px');
        e.preventDefault();
        measure();
        return true;
      }
    }
    split.onkeydown = e=>resize('key',e);
    split.onpointerdown = e=>{
      if (pointer===undefined && resize('start',e)) {
        pointer=e.pointerId;
        split.setPointerCapture(pointer);
      }
    };
    split.onpointermove = e=>{ if (e.pointerId===pointer) resize('move',e); };
    split.onpointerup = split.onpointercancel = split.onlostpointercapture = e=>{
      if (e.pointerId===pointer) { pointer=undefined; resize('end',e); }
    };
    function paint(frame) {
      if (!live() || !surface?.paint(frame)) return false;
      const width = frame.pan_width||0;
      area.toggleAttribute('data-pans',width>0);
      area.firstElementChild.style.inlineSize = width ? width+'px' : '';
      return true;
    }
    function retire() {
      if (!live()) return;
      observer.disconnect();
      surface?.retire();
      owners.delete(root);
      rows.clear();
      root.replaceChildren();
    }
    const handle = Object.freeze({update,paint,theme:r=>live() && !!surface?.theme(r),retire});
    owners.set(root,handle);
    return handle;
  }
  return Object.freeze({mount});
})();
