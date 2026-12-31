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
