'use strict';

// This adapter only runs in the private loopback page. The launcher secret
// never leaves memory. WebCrypto separates each viewer, room and document
// into an opaque storage name and an independent, non-exportable key.
async function reviewSlot(scope,path) {
  const encode = text => new TextEncoder().encode(text);
  const source = await crypto.subtle.importKey('raw',encode(key),'HKDF',false,['deriveBits']);
  const bits = await crypto.subtle.deriveBits({name:'HKDF',hash:'SHA-256',
    salt:encode('hashish/markdown-reviews/v1'),info:encode(JSON.stringify([scope,path]))},source,512);
  const name = btoa(String.fromCharCode(...new Uint8Array(bits,0,32)));
  const secret = await crypto.subtle.importKey('raw',new Uint8Array(bits,32),'AES-GCM',false,['encrypt','decrypt']);
  return {name,secret,version:0};
}

// Unsent notes never go to the server for preflight. Screen common pasted
// secrets locally too. Durable applies the full credential policy on Send.
function privateReview(text) {
  const value = text.replace(/\\u([0-9a-f]{4})/gi,(_,hex) => String.fromCharCode(parseInt(hex,16)))
    .replace(/\\(["/])/g,'$1');
  return value.includes(key) || /:\/\/(?:127\.0\.0\.1|localhost):\d+\/#|:\/\/[^\s/"'?#<>]*@/i.test(value) ||
    /\b(?:github_pat_|gh[pousr]_)[a-z0-9_]{16,}|\bbearer\s+[-\w.~+/]{6,}|-----BEGIN [\w ]*PRIVATE KEY/i.test(value) ||
    /\b(?:(?:proxy[-_ ]?)?authorization|(?:set[-_ ]?)?cookie|(?:access|refresh|id|bearer|github|gh)?[-_ ]?token|device[-_ ]?code|passw(?:or)?d|(?:client[-_ ]?)?secret|api[-_ ]?key|private[-_ ]?key|secret[-_ ]?access[-_ ]?key|hashstack[-_ ]?(?:mongodb|neo4j)[-_ ]?(?:uri|password))['"]?\s*[:=]/i.test(value);
}

// V distinguishes an attached passage from a note whose quote was
// deliberately removed. Never coerce an invalid offset to the absent value.
function reviewNote(c) {
  if (typeof c?.quote !== 'string' || (c.deleted !== undefined && c.deleted !== true) ||
      (c.start !== undefined && !markNumber(c.start)) ||
      (c.end !== undefined && !markNumber(c.end))) return 0;
  return globalThis.VroomPanes.review_note(c.start ?? -1,c.end ?? -1,c.quote.length,c.deleted === true);
}

function validReviewDraft(state,room,path) {
  const {revision,fileRevision,hash,requestId,sending,comments} = state;
  return state.version === 1 && markNumber(revision) && revision > 0 && revision <= room.revision &&
    markNumber(fileRevision) && fileRevision > 0 && fileRevision <= revision &&
    /^sha256:[0-9a-f]{64}$/.test(hash) && /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(requestId) &&
    typeof sending === 'boolean' && Array.isArray(comments) && comments.length > 0 &&
    globalThis.VroomPanes.review_batch(comments.length,0,sending,0,0) > 0 &&
    comments.every(c => reviewNote(c) &&
      typeof c.text === 'string' && c.text.trim() && [...c.text].length <= 4000 &&
      !privateReview(c.text) && !privateReview(c.quote)) &&
    reviewBytes({...room,revision},path,comments) <= 4096;
}

// Replay only this room's consecutive, committed file versions. An
// unrelated copy of the selected words is never a recovery hint. Null
// means a proven deletion. Undefined means we could not verify the chain.
function reviewPassages(room,file,fileRevision,state) {
  if (!state.comments.length || state.pending || state.sending || !file.verified ||
      state.revision >= fileRevision || fileRevision > room.revision) return;
  const ranges = state.comments.map(c => c.deleted ? null : {start:c.start,end:c.end,gone:0});
  let version = state.fileRevision, hash = state.hash, expected = state.revision + 1, units;
  for (const entry of room.entries) {
    if (entry.inherited || entry.revision <= state.revision) continue;
    if (entry.revision > fileRevision) break;
    if (entry.revision !== expected++ || typeof entry.action !== 'string') return;
    if (entry.destination === file.path) return;
    if (entry.path !== file.path) continue;
    const c = entry.anchorChange;
    if (!['put_file','edit_file'].includes(entry.action) || !c || c.before !== version ||
        c.fromHash !== hash || !/^sha256:[0-9a-f]{64}$/.test(c.toHash) ||
        !Array.isArray(c.steps) || c.steps.length > 100 ||
        !markNumber(c.units) || c.units < 1 || c.units > 4096 ||
        !markNumber(c.afterUnits) || c.afterUnits < 1 || c.afterUnits > 4096 ||
        (units !== undefined && units !== c.units)) return;
    if (entry.action === 'edit_file') {
      if (!c.steps.length || entry.hash !== hash || entry.editDigest !== c.toHash) return;
    } else if (c.steps.length !== Number(c.fromHash !== c.toHash)) return;
    units = c.units;
    if (ranges.some(r => r && r.end > units)) return;
    for (const step of c.steps) {
      if (!Array.isArray(step) || step.length !== 3 || !step.every(markNumber)) return;
      const [left,right,inserted] = step;
      // Validate even once every selection is gone. No surviving range
      // would otherwise invoke review_shift for the rest of the batch.
      if (left > right || right > units || inserted > 4096 ||
          (left === right && (entry.action === 'edit_file' || !inserted)) ||
          units + inserted - (right - left) > 4096) return;
      for (let i = 0; i < ranges.length; i++) {
        const r = ranges[i];
        if (!r) continue;
        const result = globalThis.VroomPanes.review_shift(r.start,r.end,left,right,inserted,units,r.gone);
        if (result < 0) return;
        ranges[i] = result === 0 ? null :
          {start:(result >>> 13) & 4095,end:result & 8191,gone:result >>> 25};
      }
      units += inserted - (right - left);
    }
    if (units !== c.afterUnits) return;
    version = entry.revision;
    hash = c.toHash;
  }
  if (version !== fileRevision || hash !== file.digest || units !== file.content.length) return;
  const split = offset => /[\uDC00-\uDFFF]/.test(file.content[offset]);
  const notes = [];
  for (const [i,r] of ranges.entries()) {
    if (!r) {
      const note = state.comments[i];
      notes.push(note.deleted ? note : null);
      continue;
    }
    if (split(r.start) || split(r.end)) return;
    const quote = reviewQuote(file.content.slice(r.start,r.end));
    if (privateReview(quote)) return;
    notes.push({start:r.start,end:r.end,quote,text:state.comments[i].text});
  }
  return notes;
}

function sameReview(doc,path,state) {
  return doc?.path === path && doc.hash === state.hash && doc.revision === state.revision &&
    Array.isArray(doc.comments) && doc.comments.length === state.comments.length &&
    doc.comments.every((c,i) => ['start','end','quote','text','deleted'].every(k => c?.[k] === state.comments[i][k]));
}

// An editor can be replaced during navigation or polling. Keep one ordered
// writer per document across editors. A clear invalidates every older seal.
class ReviewDrafts extends Map {
  slots = new Map();

  constructor(scope) {
    super();
    this.scope = scope;
  }

  async restore(room,files,live) {
    await Promise.all(files.filter(f => f.path.endsWith('.md') && !this.slots.has(f.path)).map(async ({path}) => {
      let slot, state;
      try {
        slot = await reviewSlot(this.scope,path);
        const raw = sessionStorage.getItem(slot.name);
        if (raw !== null) {
          if (raw.length > 65536) throw Error();
          const bytes = Uint8Array.from(atob(raw),c => c.charCodeAt(0));
          const data = await crypto.subtle.decrypt({name:'AES-GCM',iv:bytes.subarray(0,12)},slot.secret,bytes.subarray(12));
          const value = JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(data));
          if (!validReviewDraft(value,room,path)) throw Error();
          state = value;
        }
      } catch {
        slot ??= {version:0};
        slot.failed = true;
      }
      if (!live() || this.slots.has(path)) return;
      this.slots.set(path,slot);
      if (state) this.set(path,state);
    }));
  }

  delete(path) {
    const slot = this.slots.get(path);
    if (slot) {
      slot.version++;
      try { if (slot.name) sessionStorage.removeItem(slot.name) } catch { slot.failed = true }
    }
    return super.delete(path);
  }

  purge() {
    for (const path of this.slots.keys()) this.delete(path);
    this.slots.clear();
  }

  async save(path) {
    const slot = this.slots.get(path), state = this.get(path);
    if (!slot?.secret || !state) return;
    const ticket = ++slot.version;
    try {
      const {revision,fileRevision,hash,requestId,comments,sending} = state;
      const bytes = new TextEncoder().encode(JSON.stringify({
        version:1,revision,fileRevision,hash,requestId,comments,sending:!!sending
      }));
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const data = await crypto.subtle.encrypt({name:'AES-GCM',iv},slot.secret,bytes);
      if (ticket !== slot.version) return;
      sessionStorage.setItem(slot.name,btoa(String.fromCharCode(...iv,...new Uint8Array(data))));
      slot.failed = false;
    } catch {
      if (ticket !== slot.version) return;
      slot.failed = true;
      try { sessionStorage.removeItem(slot.name) } catch {}
    }
  }

  // Only a local commit occupying this exact slot can fence a delayed
  // write. Missing evidence leaves the original request safe to retry.
  async reconcile(room,op) {
    let confirmed = false;
    const updates = [];
    for (const [path,state] of this) {
      if (!state.comments.length) continue;
      const entry = room.entries.find(e => !e.inherited && e.revision === state.revision + 1);
      const matches = op?.action === 'comment_file' && op.path === path && op.requestId === state.requestId;
      const evidence = globalThis.VroomPanes.review_evidence(state.revision,room.revision,entry?.revision || 0,
        entry?.requestId === state.requestId,entry?.actor === taskActor() && entry.action === 'message' &&
          sameReview(entry.document,path,state),
        matches ? op.revision || 0 : 0);
      // A browser may have copied a snapshot from before the write began.
      if (!state.sending && evidence !== 1) continue;
      const decision = globalThis.VroomPanes.review_batch(state.comments.length,0,1,evidence === 1,evidence === 2);
      if (decision === 0) {
        this.delete(path);
        if (matches) confirmed = true;
      } else if (decision === 2) {
        state.sending = false;
        updates.push(this.save(path));
      }
    }
    await Promise.all(updates);
    return confirmed;
  }
}
