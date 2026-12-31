'use strict';

// DOM only. The signed V mount owns the tab plan, body visibility,
// command scopes, grants, history and proposed edits. Never pass a
// plugin an event callback, an unfiltered frame or a submission handle.
globalThis.VroomPluginPanes = (() => {
  const mounts = new WeakMap();
  let serial = 0;
  function tag(name, text) {
    const node = document.createElement(name);
    if (text !== undefined) node.textContent = text;
    return node;
  }
  function button(label, click) {
    const node = tag('button', label);
    node.type = 'button';
    node.onclick = click;
    return node;
  }
  function field(spec) {
    const control = tag(spec.kind === 'select' ? 'select' : 'input');
    if (spec.kind === 'select') {
      for (const value of spec.options) control.append(new Option(value, value));
    } else control.type = spec.kind;
    if (spec.kind === 'checkbox') control.checked = spec.value === 'true';
    else control.value = spec.value;
    control.required = spec.required;
    control.autocomplete = 'off';
    control.dataset.field = spec.key;
    return control;
  }

  function mount(root, initial, host) {
    mounts.get(root)?.retire();
    const panels = new Map(), controls = new Map();
    const layout = initial.layout;
    const owns = node => node?.closest('[data-pane-layout]') === root;
    let current, dead = false, gesture, drag;
    function send(view, event, fields = {}) {
      if (dead || current !== view || mounts.get(root) !== api || !root.isConnected) return;
      return host.event({layout, revision:view.revision, ...event}, fields);
    }
    function command(target, action) {
      if (dead || !owns(target)) return;
      // A nested layout's empty space must use its own default scope.
      const nearest = selector => {
        const node = target.closest(selector);
        return owns(node) ? node : null;
      };
      const header = nearest('[data-pane-header]');
      const body = nearest('[data-pane-body]');
      const pane = header?.dataset.paneHeader ?? body?.dataset.pane ?? '';
      const values = {};
      for (const input of controls.get(pane || current.focused) || []) {
        values[input.dataset.field] = input.type === 'checkbox' ? String(input.checked) : input.value;
      }
      return send(current, {kind:'command', pane, action, header:!!header}, values);
    }
    function drawBody(view, body, panel, head) {
      const pane = body.pane;
      panel.hidden = panel.inert = !body.shown;
      panel.replaceChildren();
      panel.onpointerdown = panel.onpointerup = panel.onpointercancel = null;
      if (!body.shown) return;
      for (const line of body.lines) panel.append(tag('p', line));
      if (body.summary) panel.append(tag('output', body.summary));
      const inputs = [];
      for (const spec of body.fields) {
        const label = tag('label', spec.label);
        const input = field(spec);
        inputs.push(input);
        label.append(input);
        panel.append(label);
      }
      controls.set(pane, inputs);
      for (const item of body.buttons) {
        const node = button(item.label, () => {
          if (current === view) command(node, item.action);
        });
        node.dataset.action = item.action;
        (item.header ? head : panel).append(node);
      }
      panel.onpointerdown = e => {
        if (!owns(e.target) || e.button !== 0) return;
        if (!view.phone) {
          if (e.target.closest('button,input,select,label,textarea,a')) return;
          return send(view, {kind:'press', pane});
        }
        if (e.pointerType !== 'touch' && e.pointerType !== 'pen') return;
        for (let at = e.target; at && at !== panel; at = at.parentElement) {
          if (getComputedStyle(at).touchAction !== 'pan-y pinch-zoom') return;
        }
        gesture = e;
      };
      panel.onpointercancel = () => { gesture = null };
      panel.onpointerup = e => {
        const from = gesture;
        gesture = null;
        if (!from || from.pointerId !== e.pointerId || !owns(e.target)) return;
        send(view, {kind:'swipe', pane, target:layout, touch:true,
          dx:Math.round(e.clientX - from.clientX), dy:Math.round(e.clientY - from.clientY)});
      };
    }

    function drawTab(view, band, tab, index) {
      const pane = tab.pane;
      const wrap = tag('span');
      wrap.dataset.paneTab = pane;
      const pick = button('', () => send(view, {kind:'tab', pane}));
      pick.id = 'plugin-tab-' + ++serial;
      pick.setAttribute('role', 'tab');
      pick.setAttribute('aria-selected', String(tab.active));
      pick.tabIndex = tab.active ? 0 : -1;
      if (tab.pending) wrap.dataset.pending = '';
      if (tab.unseen) wrap.dataset.unseen = '';
      if (host.tab) pick.append(host.tab(tab));
      else {
        if (tab.icon) pick.append(tag('span', tab.icon));
        pick.append(tag('span', tab.title));
      }
      pick.setAttribute('aria-label', tab.title + (tab.pending ? ', preview' : '') + (tab.unseen ? ', unread' : ''));
      pick.onkeydown = e => {
        if (e.shiftKey || e.altKey || e.ctrlKey || e.metaKey || e.isComposing) return;
        const key = {ArrowLeft:15, ArrowRight:16, Home:17, End:18}[e.key];
        if (!key) return;
        e.preventDefault();
        const at = e.key === 'End' ? band.tabs.length - 1 : globalThis.VroomTabControls.target(key, index, band.tabs.length);
        if (at >= 0) send(view, {kind:'tab', pane:band.tabs[at].pane});
      };
      if (!view.phone) {
        pick.draggable = true;
        pick.ondragstart = e => {
          if (!owns(e.target) || current !== view) return e.preventDefault();
          drag = pane;
          e.dataTransfer.effectAllowed = 'move';
          e.dataTransfer.setData('text/plain', '');
        };
        pick.ondragend = () => { drag = null };
      }
      pick.ondblclick = () => send(view, {kind:'keep', pane});
      wrap.append(pick);
      if (tab.closable) {
        const close = button('×', () => send(view, {kind:'close', pane, action:'closeTab'}));
        close.setAttribute('aria-label', 'Close ' + tab.title);
        wrap.append(close);
      }
      return {wrap, pick};
    }
    function dropOn(section, view, group) {
      section.ondragover = e => { if (drag && owns(e.target)) e.preventDefault() };
      section.ondrop = e => {
        const pane = drag;
        drag = null;
        if (!pane || !owns(e.target)) return;
        e.preventDefault();
        const bar = e.target.closest('[data-pane-tabs]');
        let edge = 'tabs', before = '';
        if (bar) {
          for (const item of bar.querySelectorAll('[data-pane-tab]')) {
            const r = item.getBoundingClientRect();
            if (e.clientX < r.left + r.width / 2) { before = item.dataset.paneTab; break }
          }
        } else {
          const body = e.target.closest('[data-pane-body]');
          if (!body) return;
          const r = body.getBoundingClientRect();
          if (!r.width || !r.height) return;
          edge = ['center','left','right','top','bottom'][globalThis.VroomTabControls.drop(
            Math.round(10000 * (e.clientX-r.left) / r.width), Math.round(10000 * (e.clientY-r.top) / r.height))];
          if (!edge) return;
        }
        send(view, {kind:'drop', pane, target:layout, group, edge, before});
      };
    }
    function update(view) {
      if (dead || view.layout !== layout || !Number.isSafeInteger(view.revision) ||
          view.revision <= (current?.revision ?? 0)) return false;
      const follow = owns(document.activeElement) && document.activeElement.matches('[role=tab]');
      current = view;
      gesture = drag = null;
      controls.clear();
      const sections = new Map(), tabs = new Map(), bodies = new Map();
      for (const body of view.bodies) bodies.set(body.pane, body);
      for (const [id, panel] of panels) {
        if (!bodies.has(id)) {
          panel.replaceChildren();
          panel.onpointerdown = panel.onpointerup = panel.onpointercancel = null;
          panels.delete(id);
        }
      }
      root.replaceChildren();
      root.dataset.pluginPanes = view.phone ? 'chips' : 'split';
      root.dataset.paneLayout = layout;
      for (const band of view.bands) {
        const section = tag('section'), bar = tag('div'), list = tag('div');
        section.dataset.paneGroup = band.group;
        if (band.focused) section.dataset.focused = '';
        bar.dataset.paneTabs = '';
        list.setAttribute('role', 'tablist');
        list.setAttribute('aria-label', band.group);
        for (const [index, tab] of band.tabs.entries()) {
          const {wrap, pick} = drawTab(view, band, tab, index);
          list.append(wrap);
          tabs.set(tab.pane, pick);
          sections.set(tab.pane, section);
        }
        if (host.bar) bar.append(host.bar(band, list));
        else bar.append(list);
        const active = band.tabs.find(t => t.active);
        if (band.end) {
          const end = host.end ? host.end(band) : tag('span', band.end);
          end.dataset.paneGroupEnd = '';
          bar.append(end);
        }
        if (active && !view.phone) {
          const menu = tag('details'), title = tag('summary', '⋯');
          menu.dataset.paneGroupMenu = '';
          title.setAttribute('aria-label', 'Tab actions for ' + active.title);
          menu.append(title);
          for (const [action, label] of [['closeOthers','Close other tabs'], ['closeRight','Close tabs to the right'], ['closeAll','Close all tabs']]) {
            menu.append(button(label, () => send(view, {kind:'close', pane:active.pane, action})));
          }
          bar.append(menu);
        }
        section.append(bar);
        if (!view.phone) dropOn(section, view, band.group);
        root.append(section);
      }
      for (const body of view.bodies) {
        const {pane} = body;
        const parent = sections.get(pane) || root;
        const panel = panels.get(pane) || tag('section');
        panels.set(pane, panel);
        panel.dataset.paneBody = '';
        panel.dataset.pane = pane;
        panel.setAttribute('role', 'tabpanel');
        panel.tabIndex = 0;
        const tab = tabs.get(pane);
        if (tab) {
          panel.id = tab.id + '-body';
          panel.setAttribute('aria-labelledby', tab.id);
          tab.setAttribute('aria-controls', panel.id);
        } else panel.removeAttribute('aria-labelledby');
        const head = tag('header');
        head.dataset.paneHeader = pane;
        drawBody(view, body, panel, head);
        if (head.childElementCount) parent.append(head);
        parent.append(panel);
      }
      if (follow) tabs.get(view.focused)?.focus({preventScroll:true});
      return true;
    }
    function retire() {
      if (dead) return;
      dead = true;
      gesture = drag = current = null;
      controls.clear();
      for (const panel of panels.values()) {
        panel.onpointerdown = panel.onpointerup = panel.onpointercancel = null;
        panel.replaceChildren();
      }
      panels.clear();
      root.replaceChildren();
      delete root.dataset.pluginPanes;
      delete root.dataset.paneLayout;
      mounts.delete(root);
    }
    const api = Object.freeze({update, command, retire});
    mounts.set(root, api);
    if (!update(initial)) { retire(); throw Error('Invalid pane view') }
    return api;
  }
  return Object.freeze({mount});
})();
