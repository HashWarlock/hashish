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

  return Object.freeze({bindFigures,ScrollGesture,settleMs,LiveRows,preview,
    shown:v.shown_answer,dispatch:v.dispatch_answer,receipt:v.answer_receipt,retained:v.retained_row,route:v.transcript_resume_route});
})();
