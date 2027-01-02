// Browser-only operations. V validates actions and returns the next
// markup, input identity and disposition of a user-opened blank tab.
(() => {
  const root = document.querySelector('#controls');
  const key = root.dataset.key;
  delete root.dataset.key;
  let version = 0, turn = 0, busy = false, stopped = false;
  let sequence = 0, timer, popup, owner, completed = '';
  const send = (op, item = '', value = '', keepalive = false) => fetch(location.pathname, {
    method: 'POST', mode: 'same-origin', cache: 'no-store', redirect: 'error',
    headers: {'Content-Type': 'application/json', 'X-Vroom-Form': key},
    body: JSON.stringify({op, item, value, version, turn}), keepalive,
  });
  function drop() {
    if (popup && !popup.closed) popup.close();
    popup = undefined;
  }
  function render(frame) {
    if (stopped || frame.version < version) return;
    ({version, turn} = frame);
    if (popup) {
      if (frame.tab === 2 || turn !== owner || popup.closed) drop();
      else if (frame.tab === 1) {
        popup.location.replace(frame.address);
        popup = undefined;
      }
    }
    if (frame.markup) {
      const next = document.createElement('template');
      next.innerHTML = frame.markup;
      const prev = root.querySelector('[data-field]');
      const field = next.content.querySelector('[data-field]');
      const focused = document.activeElement;
      const same = prev && field && prev.dataset.field === field.dataset.field;
      if (same) {
        prev.querySelector('[data-providers-submit]').disabled =
          field.querySelector('[data-providers-submit]').disabled;
        field.replaceWith(prev);
      }
      root.replaceChildren(next.content);
      if (same && prev.contains(focused)) focused.focus({preventScroll:true});
      else root.querySelector('[data-providers-method-start], [data-providers-prompt], [data-providers-option]')?.focus();
    }
    if (completed !== frame.done) {
      completed = frame.done;
      root.dispatchEvent(new CustomEvent('vroom-sign-in', {bubbles:true, detail:completed}));
    }
    clearTimeout(timer);
    timer = setTimeout(() => run('status'), frame.poll ? 200 : 1500);
  }
  async function run(op, item, value, open) {
    // A status poll never takes precedence over a press. Ignore a
    // superseded poll even if it returns after the user's command.
    if (stopped || (busy && op !== 'cancel')) return;
    const id = ++sequence;
    busy = op !== 'status';
    clearTimeout(timer);
    try {
      if (open) {
        drop();
        try {
          popup = window.open('about:blank', '_blank');
          if (popup) popup.opener = null;
        } catch { drop(); }
      }
      let response = await send(op, item, value);
      if (id !== sequence) return;
      if (response.status === 409) {
        drop();
        response = await send('status');
      }
      if (!response.ok) throw Error();
      const frame = await response.json();
      if (id !== sequence) return;
      if (open) owner = frame.turn;
      render(frame);
    } catch {
      if (id !== sequence) return;
      drop();
      stopped = true;
      root.setAttribute('role','alert');
      root.setAttribute('data-error-line','');
      root.textContent = 'Sign-in is unavailable. Reopen it to try again.';
    } finally {
      if (id === sequence) busy = false;
    }
  }
  root.addEventListener('click', async event => {
    const button = event.target.closest('button');
    if (!button || button.disabled) return;
    const input = root.querySelector('[data-providers-prompt]');
    if (button.hasAttribute('data-toggle')) {
      const show = input.type === 'password';
      input.type = show ? 'text' : 'password';
      button.textContent = show ? 'Hide' : 'Show';
      button.setAttribute('aria-pressed', String(show));
      input.focus();
    } else if (button.hasAttribute('data-copy')) {
      try {
        await navigator.clipboard.writeText(root.querySelector('output').textContent);
        button.textContent = 'Copied';
      } catch { button.textContent = 'Select the code to copy it'; }
    } else {
      const {action, item} = button.dataset;
      run(action, item, action === 'answer' ? (input?.value ?? item) : '', button.hasAttribute('data-popup'));
    }
  });
  root.addEventListener('keydown', event => {
    if (event.key === 'Enter' && event.target.matches('input')) root.querySelector('[data-providers-submit]')?.click();
    if (event.key === 'Escape') {
      const cancel = root.querySelector('[data-providers-cancel]');
      if (!cancel) return;
      event.preventDefault();
      event.stopPropagation();
      cancel.click();
    }
  });
  window.addEventListener('pagehide', () => {
    stopped = true;
    clearTimeout(timer);
    drop();
    root.replaceChildren();
    void send('leave', '', '', true).catch(() => {});
  }, {once:true});
  run('mount');
})();
