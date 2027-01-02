'use strict';

// Adapted from Pi transcript/list/gesture.ts and live-store.ts (MIT,
// docs/vroom/PI-LICENSE). V chooses the next state and owns frame tickets.
// Browser handles and callbacks stay in this document.
globalThis.VroomReader = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  const settleMs = v.transcript_delay(true);
  const clock = {
    now:() => performance.now(),
    frame:run => {
      const id = requestAnimationFrame(run);
      return () => cancelAnimationFrame(id);
    },
  };

  class ScrollGesture {
    #state = 0;
    #cancel;
    #clock;
    #moving;
    #settled;
    constructor(settled,moving,time = clock) {
      this.#settled = settled;
      this.#moving = moving;
      this.#clock = time;
    }
    get active() { return this.#state !== 0 }
    get pressed() { return this.#state === 1 || this.#state === 2 }
    press() { this.#change(1) }
    lift() { this.#change(2) }
    wheel() { this.#change(3) }
    scrolled() { this.#change(4) }
    rested() { this.#change(5) }
    dispose() {
      this.#cancel?.();
      this.#cancel = undefined;
      this.#state = 0;
    }
    #change(event,late = false) {
      const moving = event === 6 && !late && this.#moving();
      const state = v.transcript_gesture(this.#state,event,late,moving);
      if (state < 0) return;
      this.dispose();
      this.#state = state;
      if (!state) return this.#settled();
      if (state < 3) return;
      const due = this.#clock.now() + (state === 3 ? settleMs : 0);
      const check = () => {
        if (this.#cancel !== cancel) return;
        this.#cancel = undefined;
        this.#change(6,this.#clock.now() - due > v.transcript_delay(false));
      };
      let cancel;
      if (state === 3) {
        const timer = setTimeout(check,settleMs);
        cancel = () => clearTimeout(timer);
      } else cancel = this.#clock.frame(check);
      this.#cancel = cancel;
    }
  }

  // Queue at most one draw per running task per frame. A replacement
  // retires every callback from the previous room before rendering.
  class LiveRows {
    #last = 0n;
    #ticket = 0n;
    #cancel;
    #pending = new Map();
    #owner = {};
    #clock;
    constructor(time = clock) { this.#clock = time }
    publish(key,draw) {
      const ticket = v.transcript_ticket(this.#last,this.#ticket,true);
      if (ticket < 0n) throw Error('Transcript frames exhausted');
      this.#pending.set(key,draw);
      if (ticket === 0n) return;
      this.#ticket = this.#last = ticket;
      this.#cancel = this.#clock.frame(() => this.#deliver(ticket,false));
    }
    settle() { this.#deliver(0n,true) }
    #deliver(ticket,settle) {
      if (!v.transcript_frame(this.#ticket,ticket,settle)) return;
      if (settle) this.#cancel?.();
      this.#ticket = 0n;
      this.#cancel = undefined;
      const ready = this.#pending, owner = this.#owner;
      this.#pending = new Map();
      for (const callback of ready.values()) {
        if (this.#owner !== owner) break;
        callback();
      }
    }
    clear() {
      this.#cancel?.();
      this.#cancel = undefined;
      this.#ticket = 0n;
      this.#pending.clear();
      this.#owner = {};
    }
  }

  function preview(current,task,committed) {
    return !!v.transcript_preview(current,task.kind === 'generation',task.status === 'running',
      committed,!!task.preview,!!task.streamSteps?.before?.length,!!task.streamSteps?.after?.length);
  }
  // Compare only the three fields in Pi's ModelChoice. An absent saved
  // value is loading, null is the agent default. Length and grant checks,
  // overlap and reply policy run in V.
  function pickKind(value) {
    const length = s => typeof s === 'string' ? s.length : 0;
    return v.pick_kind(value === undefined,value === null,length(value?.provider),length(value?.model),
      globalThis.VroomSession?.levels.indexOf(value?.thinking) ?? -1);
  }
  function relation(a,b) {
    return v.pick_relation(pickKind(a),pickKind(b),a?.provider === b?.provider,
      a?.model === b?.model,a?.thinking === b?.thinking);
  }
  const levelPicked = (a,b) => relation(a,b) === 2;
  function shownPick(pending,saved,attached=true,read=true,configure=true) {
    const over = pending?.over.some(item => relation(item,saved) === 1);
    return v.pick_visible(attached,read,configure,!!pending,!!over) ? pending : undefined;
  }
  const snapshot = value => value == null ? value : Object.freeze({
    provider:value.provider,model:value.model,thinking:value.thinking,
  });

  // Use a distinct scope object per reader, conversation and grant life.
  // read() supplies current scope, read/configure grants, saved value,
  // setter and a formatter for approved refusal text. Never echo raw errors.
  class ModelChoice {
    #read;
    #scope;
    #notify;
    #pending;
    #notice;
    #requests = new Set();
    constructor(read,notify) {
      const scope = read().scope;
      if (!scope || typeof scope !== 'object') throw Error('Missing model choice scope');
      this.#read = read;
      this.#scope = scope;
      this.#notify = notify;
    }
    #current() {
      if (!this.#read) return;
      const row = this.#read();
      if (row?.scope !== this.#scope || row.read !== true || pickKind(row.saved) < 0) {
        this.close();
        return;
      }
      const writable = row.configure === true && typeof row.set === 'function';
      this.#pending = shownPick(this.#pending,row.saved,true,true,writable);
      if (!writable) {
        this.#requests.clear();
        this.#notice = undefined;
      }
      return row;
    }
    get state() {
      const row = this.#current();
      return {chosen:this.#pending?.choice ?? row?.saved,notice:this.#notice,choose:this.choose};
    }
    choose = input => {
      const row = this.#current();
      const choice = snapshot(input);
      if (!v.pick_allowed(!!row,row?.read === true,row?.configure === true,
        typeof row?.set === 'function',pickKind(row?.saved),pickKind(choice))) return false;
      const previous = this.#pending;
      const level = levelPicked(previous?.choice ?? row.saved,choice);
      const over = previous ? [...previous.over] : [snapshot(row.saved)];
      if (previous && !over.some(x => relation(x,previous.choice) === 1)) over.push(previous.choice);
      const mine = {choice,over};
      this.#pending = mine;
      this.#notice = undefined;
      this.#requests.add(mine);
      const finish = taken => {
        const fresh = this.#current();
        const result = v.pick_reply(!!fresh,fresh?.configure === true,
          this.#requests.delete(mine),mine === this.#pending,taken);
        if (!result) return;
        if (result === 1) {
          mine.over = mine.over.filter(x => relation(x,choice) !== 1);
        } else {
          if (result === 3) this.#pending = undefined;
          const line = fresh.refusal?.(choice,level) || (level ? choice.thinking : choice.model);
          const text = this.#notice ? this.#notice.text + '; ' + line : line;
          const notice = {text,onClose:() => {
            if (this.#notice !== notice) return;
            this.#notice = undefined;
            this.#notify?.();
          }};
          this.#notice = notice;
        }
        this.#notify?.();
      };
      let request;
      try { request = row.set(choice) }
      catch { request = Promise.reject() }
      Promise.resolve(request).then(result => finish(result !== false),() => finish(false));
      this.#notify?.();
      return true;
    };
    close() {
      this.#requests.clear();
      this.#pending = this.#notice = this.#read = this.#scope = this.#notify = undefined;
    }
  }

  // The V renderer owns all labels, amounts and detail templates. Inspect
  // the container's actual layout only at open, then keep that composition.
  function bindFigures(root) {
    let active;
    function close() {
      if (!active) return;
      const {trigger,detail} = active;
      active = undefined;
      trigger.setAttribute('aria-expanded','false');
      detail.remove();
    }
    function open(event) {
      const trigger = event.target.closest('[data-figure]');
      const body = trigger?.nextElementSibling?.content;
      if (!body || trigger.disabled || !root.contains(trigger)) return;
      const same = active?.trigger === trigger;
      close();
      if (same) return;
      const detail = document.createElement('div');
      detail.setAttribute('popover','auto');
      detail.setAttribute('role','dialog');
      detail.dataset.figureDetail = trigger.dataset.figure;
      detail.append(body.cloneNode(true));
      detail.setAttribute('aria-label',detail.querySelector('h2').textContent);
      const cache = root.querySelector('[data-figure=cache]');
      if (trigger.dataset.figure === 'context' && !cache.checkVisibility()) {
        const second = cache.nextElementSibling.content.cloneNode(true);
        const title = second.querySelector('h2'), heading = document.createElement('h3');
        heading.textContent = title.textContent;
        title.replaceWith(heading);
        detail.append(second);
      }
      active = {trigger,detail};
      trigger.setAttribute('aria-expanded','true');
      detail.addEventListener('toggle',() => {
        if (active?.detail === detail && !detail.matches(':popover-open')) close();
      });
      root.append(detail);
      detail.tabIndex = -1;
      detail.showPopover({source:trigger});
      const rect = trigger.getBoundingClientRect();
      detail.style.left = Math.max(4,Math.min(innerWidth-detail.offsetWidth-4,rect.right-detail.offsetWidth))+'px';
      detail.style.top = Math.max(4,rect.top-detail.offsetHeight-4)+'px';
      detail.focus({preventScroll:true});
    }
    const removal = new MutationObserver(() => {
      if (active && !root.contains(active.trigger)) close();
    });
    removal.observe(root,{childList:true});
    root.addEventListener('click',open);
    window.addEventListener('popstate',close);
    return () => {
      removal.disconnect();
      root.removeEventListener('click',open);
      window.removeEventListener('popstate',close);
      close();
    };
  }

  return Object.freeze({ModelChoice,shownPick,levelPicked,bindFigures,ScrollGesture,settleMs,LiveRows,preview,
    shown:v.shown_answer,dispatch:v.dispatch_answer,receipt:v.answer_receipt,retained:v.retained_row,route:v.transcript_resume_route});
})();
