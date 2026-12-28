'use strict';

// The DOM presents an ordered V splice result. Only spans we created can
// designate a file. Clipboard and IME input can contribute plain text.
function inlinePrompt(initial,changed,unavailable) {
  const field = node('div','inline-prompt');
  field.id = 'vroom-inline-prompt';
  field.contentEditable = 'true';
  field.setAttribute('role','textbox');
  field.setAttribute('aria-label','Prompt');
  field.setAttribute('aria-multiline','true');
  const model = globalThis.VroomPrompt;
  const chips = new WeakMap();
  const width = child => chips.has(child) ? 1 : child.textContent.length;
  const flat = (list,chip) => list.map(p=>typeof p==='string' ? p : chip(p)).join('');
  const packed = model.splice([],0,0,initial);
  if (!packed) return null;
  let parts = packed.parts, caret = packed.caret, composing = false;
  const text = () => flat(parts,()=>'\ufffc');
  function offset(parent,index) {
    let position = 0;
    for (const [i,child] of [...field.childNodes].entries()) {
      if (parent===field && index===i) return position;
      if (child===parent && child.nodeType===Node.TEXT_NODE) return position+index;
      position += width(child);
    }
    return parent===field && index===field.childNodes.length ? position : -1;
  }
  function selection(range) {
    const sel = window.getSelection();
    if (!range && sel.rangeCount) range = sel.getRangeAt(0);
    const start = range ? offset(range.startContainer,range.startOffset) : -1;
    const end = range ? offset(range.endContainer,range.endOffset) : -1;
    return {text:text(),start,end};
  }
  function focus() {
    field.focus();
    let left = caret;
    for (const [i,child] of [...field.childNodes].entries()) {
      if (!left) return window.getSelection().collapse(field,i);
      if (!chips.has(child) && left<=width(child)) return window.getSelection().collapse(child,left);
      left -= width(child);
    }
    window.getSelection().collapse(field,field.childNodes.length);
  }
  function paint() {
    field.replaceChildren(...parts.map(part=>{
      if (typeof part==='string') return document.createTextNode(part);
      const chip = node('span','prompt-file','@'+part.path);
      chip.contentEditable = 'false';
      chips.set(chip,part);
      return chip;
    }));
    // Keep an actual caret position on the final empty line. Blink and
    // WebKit may otherwise retarget typing to before a trailing newline.
    if (text().endsWith('\n')) field.append(document.createElement('br'));
  }
  function apply(result) {
    if (!result) { unavailable(); return false }
    ({parts,caret} = result);
    paint();
    focus();
    changed(parts);
    return true;
  }
  function replace(start,end,insert) {
    return apply(model.splice(parts,start,end,insert));
  }
  function insert(value,range=selection()) {
    return replace(range.start,range.end,[value]);
  }
  function remove(ref) {
    let at = 0;
    for (const part of parts) {
      if (ref===part) return replace(at,at+1,[]);
      at += typeof part==='string' ? part.length : 1;
    }
    return false;
  }
  field.onpaste = e => {
    e.preventDefault();
    const value = e.clipboardData?.getData('text/plain');
    if (value) insert(value.replace(/\r\n?/g,'\n'));
  };
  field.ondragstart = e => e.preventDefault();
  field.onbeforeinput = e => {
    if (composing || e.isComposing || !e.cancelable) return;
    e.preventDefault();
    const range = selection(e.getTargetRanges?.()[0]);
    if (range.start<0 || range.end<range.start) return;
    if (e.inputType==='insertParagraph' || e.inputType==='insertLineBreak') return insert('\n',range);
    if (['insertText','insertReplacementText'].includes(e.inputType) && typeof e.data==='string') {
      return insert(e.data,range);
    }
    if (!e.inputType.startsWith('delete')) return;
    let {start,end,text} = range;
    if (e.inputType==='deleteContentBackward') {
      const cursor = selection();
      let at = 0;
      for (const part of parts) {
        if (typeof part!=='string' && model.revert(true,cursor.start,cursor.end,at)) {
          return replace(at,at+1,['@'+part.path]);
        }
        at += typeof part==='string' ? part.length : 1;
      }
    }
    // Browsers normally supply the target grapheme. Handle a collapsed
    // fallback without ever cutting a Unicode scalar in half.
    if (start===end && e.inputType.endsWith('Backward') && start) {
      start -= /[\udc00-\udfff]/.test(text[start-1]) ? 2 : 1;
    } else if (start===end && e.inputType.endsWith('Forward') && end<text.length) {
      end += text.codePointAt(end)>65535 ? 2 : 1;
    }
    if (start!==end) replace(start,end,[]);
  };
  // A browser can make a non-cancellable native edit during composition.
  // Recheck the actual nodes. Never reconstruct a chip from a label.
  function reconcile() {
    const list = [];
    for (const child of field.childNodes) {
      if (chips.has(child)) list.push(chips.get(child));
      else if (child.nodeType===Node.TEXT_NODE) list.push(child.data);
      else if (child.nodeName!=='BR') { paint(); focus(); return }
    }
    const updated = model.splice([],0,0,list);
    const end = selection().end;
    if (!updated || end<0 || end>updated.caret) { paint(); focus(); unavailable(); return }
    apply({...updated,caret:end});
  }
  field.addEventListener('compositionstart',()=>{ composing=true });
  field.addEventListener('compositionend',()=>{ composing=false; reconcile() });
  field.oninput = e => { if (!composing && !e.isComposing) reconcile() };
  paint();
  return {field,focus,selection,insert,remove,
    value:()=>flat(parts,p=>'@'+p.path),
    draft:refs=>parts.map(p=>typeof p==='string' ? p : refs.indexOf(p))};
}

// File handles and bytes belong to the open dialog only. Explicit
// confirmation is required because a saved lifecycle file is shared.
function promptUpload(room,live,changed,canAdd,saved) {
  const choose = node('input'), path = node('input'), status = muted('');
  choose.type = 'file';
  choose.accept = '.md,.txt,.json';
  choose.hidden = true;
  path.maxLength = 64;
  path.autocomplete = 'off';
  path.setAttribute('aria-label','New file path');
  status.setAttribute('role','status');
  const upload = button('Upload file',()=>choose.click());
  const save = button('Save and attach',commit), cancel = button('Cancel upload',clear);
  const stage = node('section','stack prompt-upload',status,node('label','','New file path',path),
    muted('Product readers can see saved files. Use a new .md, .txt or .json path.'),
    node('div','row',save,cancel));
  stage.hidden = true;
  let pending;
  function reset() {
    pending?.op?.abort();
    pending = null;
    stage.hidden = true;
    upload.disabled = false;
    path.value = choose.value = status.textContent = '';
  }
  function clear() {
    if (busy) return;
    reset();
    changed();
  }
  function select(files) {
    if (pending || !files?.length || !live() || busy) return;
    const file = files[0];
    const valid = files.length===1 && file.size>0 && file.size<=4096 && /\.(md|txt|json)$/i.test(file.name);
    pending = valid ? {file,requestId:crypto.randomUUID()} : {};
    stage.hidden = false;
    upload.disabled = true;
    save.disabled = path.disabled = !valid;
    path.value = valid ? 'plan/'+file.name.toLowerCase() : '';
    save.textContent = 'Save and attach';
    status.textContent = valid ? file.name+' · '+file.size+' bytes · Local only' :
      'Choose one text, Markdown or JSON file of 1 to 4,096 bytes.';
    changed();
    stage.scrollIntoView({block:'nearest'});
    (valid ? path : cancel).focus();
  }
  choose.onchange = () => select(choose.files);
  function bind(target) {
    target.ondragover = e => e.preventDefault();
    target.ondrop = e => {
      e.preventDefault();
      select(e.dataTransfer?.files);
    };
  }
  path.onkeydown = e=>{ if (e.key==='Enter') e.preventDefault() };
  async function commit() {
    if (busy || !live() || !pending?.file || pending.op) return;
    const item = pending, name = path.value;
    if (!validFilePath(name)) {
      status.textContent = 'Use a lifecycle path such as plan/brief.md.';
      return;
    }
    if (!canAdd(name)) {
      status.textContent = 'Choose an unused path and review the other files. Up to four files can be attached.';
      return;
    }
    if (item.path && item.path!==name) item.requestId = crypto.randomUUID();
    item.path = name;
    item.op = new AbortController();
    status.textContent = 'Saving file…';
    save.disabled = true;
    lock(true);
    let receipt, invalidText = false;
    try {
      const bytes = new Uint8Array(await item.file.arrayBuffer());
      if (item!==pending || !live() || bytes.length!==item.file.size) return;
      let content;
      try {
        content = new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(bytes);
        if (content.includes('\0')) throw Error();
      } catch { invalidText = true; return }
      const args = {id:room.id,revision:room.revision,requestId:item.requestId,path:name,content};
      const result = await request('vroom.upload',args,room.product,item.op.signal);
      if (result?.product===room.product && result.id===room.id && result.path===name &&
          result.requestId===item.requestId && result.revision===room.revision+1 &&
          await matchesReviewDigest(result,bytes)) receipt = result;
    } catch {} finally {
      lock(false);
      if (item===pending && live() && !receipt) {
        item.op = null;
        save.disabled = invalidText;
        save.textContent = 'Retry upload';
        status.textContent = invalidText ? 'Choose a UTF-8 file without null characters.' :
          'Save unconfirmed. Retry with the same path or refresh the room to check.';
      }
    }
    if (item===pending && live() && receipt) await saved(receipt);
  }
  return {choose,upload,stage,bind,reset,active:()=>!!pending};
}
