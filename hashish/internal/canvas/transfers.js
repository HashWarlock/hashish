'use strict';

// Local File objects never enter the transcript, the attachment picker or
// browser storage. A card belongs to this editor and one lifecycle folder.
class LifecycleTransfers {
  jobs = [];
  constructor(editor,room) {
    this.editor = editor;
    this.scope = vrooms.draftKey(room,'files',taskActor());
  }

  live() {
    const e = this.editor;
    return vrooms.files === e && e.panel?.isConnected && e.room === vrooms.current &&
      e.editable && !e.room.archived && canReadRooms(product) && product.id === e.room.product &&
      allow('vroom.write') && this.scope === vrooms.draftKey(e.room,'files',taskActor());
  }

  choice(job) {
    const e = this.editor, path = job.path;
    const prior = this.jobs.find(row => row.path === path);
    const draft = e.drafts.has(path) || e.reviews.has(path) ||
      Array.from(e.drafts.values()).some(d => d.path === path);
    return VroomFiles.choice(this.live(),validFilePath(path),job.file.size,e.files.size,
      e.files.has(path),prior !== job,draft);
  }

  drop(target,folder) {
    target.ondragover = event => {
      if (!event.dataTransfer?.types.includes('Files')) return;
      event.preventDefault();
      event.dataTransfer.dropEffect = this.live() && !busy ? 'copy' : 'none';
      target.classList.add('file-hover');
    };
    target.ondragleave = () => target.classList.remove('file-hover');
    target.ondrop = event => {
      event.preventDefault();
      target.classList.remove('file-hover');
      if (target.isConnected) this.pick(event.dataTransfer?.files,folder);
    };
  }

  mount(top,folder) {
    const e = this.editor;
    if (!this.live()) { this.jobs = []; return; }
    const picker = node('input');
    picker.id = 'lifecycle-picker';
    picker.type = 'file';
    picker.accept = '.md,.txt,.json';
    picker.multiple = picker.hidden = true;
    picker.onchange = () => {
      if (picker.isConnected) this.pick(picker.files,folder);
      picker.value = '';
    };
    const upload = fileControl('upload','Upload files',() => picker.click());
    upload.prepend(icon('M12 16V3m-5 5 5-5 5 5M4 14v6h16v-6'));
    top.append(upload,picker);
    this.drop(e.panel,folder);
    this.list = node('div','file-transfers',...this.jobs.map(job => job.card));
    this.list.setAttribute('role','group');
    this.list.setAttribute('aria-label','Pending uploads');
    e.panel.append(muted('Drop files here or on a stage. Markdown, text or JSON up to 4 KiB each.'),this.list);
    this.update();
  }

  pick(files,folder) {
    if (busy || !this.live() || !files?.length) return;
    if (!VroomFiles.accept(true,this.jobs.length,files.length)) {
      return this.editor.report('Keep up to 16 files in the upload list.',true);
    }
    this.editor.report('');
    const first = this.jobs.length;
    for (const file of files) {
      const name = node('input'), status = node('small'), send = button('Upload'), cancel = button('Cancel');
      name.autocomplete = 'off';
      name.spellcheck = false;
      name.value = file.name.toLowerCase();
      name.setAttribute('aria-label','File name in ' + folder);
      status.setAttribute('role','status');
      const card = node('section','file-transfer',
        node('strong','',file.name + ' · ' + file.size.toLocaleString() + ' bytes'),
        node('label','',folder + '/',name),status,node('div','actions',cancel,send));
      const job = {file,name,card,status,send,cancel,path:folder + '/' + name.value};
      name.oninput = () => {
        if (job.reading || job.sending) return;
        job.path = folder + '/' + name.value;
        job.retry = job.error = null;
        this.update();
      };
      cancel.onclick = () => {
        if (job.sending) return;
        this.remove(job);
        this.update();
        $('#lifecycle-upload')?.focus();
      };
      this.jobs.push(job);
      this.list.append(card);
    }
    this.update();
    this.jobs[first].name.focus();
  }

  remove(job) {
    this.jobs = this.jobs.filter(row => row !== job);
    job.card.remove();
    job.reading = job.file = job.retry = null;
  }

  update() {
    if (!this.live()) return;
    const hints = ['Unavailable.','Shared with product readers on upload.',
      'This file exists. Replace it for all product readers?',
      'Finish or cancel the earlier upload to this path.',
      'Save or discard the draft or review for this path first.',pathHelp,
      'Choose a file of 1 to 4,096 bytes.','This Vroom has 64 files.'];
    for (const job of this.jobs) {
      const {name,send,cancel,status,path} = job, choice = this.choice(job);
      const revision = this.editor.room.revision;
      if (job.retry && job.retry.args.revision !== revision) job.retry = null;
      name.disabled = Boolean(job.reading || job.sending);
      cancel.disabled = Boolean(job.sending);
      send.disabled = name.disabled || ![1,2].includes(choice);
      send.textContent = choice === 2 ? 'Replace' : job.retry ? 'Retry' : 'Upload';
      status.textContent = job.sending ? 'Saving…' : job.reading ? 'Reading…' :
        [job.error,hints[choice]].filter(Boolean).join(' ');
      status.classList.toggle('file-error',Boolean(job.error) || choice >= 4);
      send.onclick = () => this.save(job,choice,path,revision);
    }
  }

  async save(job,shown,path,revision) {
    const e = this.editor;
    if (busy || !this.live() || job.reading || job.sending || !this.jobs.includes(job)) return;
    const current = () => this.live() && this.jobs.includes(job) && job.path === path;
    const authorized = content => VroomFiles.commit(shown,this.choice(job),
      revision === e.room.revision,current(),!busy && !e.operation && !dialog.open,content);
    if (!authorized(0)) return this.update();
    job.error = null;
    job.reading = true;
    this.update();
    let prepared = job.retry;
    try {
      if (!prepared) {
        const bytes = await job.file.arrayBuffer();
        if (!current() || !authorized(0)) return;
        let content;
        try { content = new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(bytes) } catch {}
        const check = lifecycleContent(path,content,job.file.size,bytes.byteLength);
        if (check) { job.error = fileIssue[check]; return; }
        const digest = await lifecycleDigest(bytes);
        if (!current() || !authorized(check)) return;
        prepared = {digest,actor:taskActor(),args:{id:e.room.id,revision,path,content,
          action:'put_file',requestId:crypto.randomUUID()}};
      }
      if (!authorized(0)) return;
      job.sending = prepared;
    } catch {
      job.error = 'Could not read this file. Try again.';
      return;
    } finally {
      job.reading = false;
      if (current()) this.update();
    }
    // Once a write is in flight a local abort cannot undo its commit.
    // Keep the exact request until the authenticated read settles it.
    lock(true);
    try { await request('vroom.write',prepared.args,e.room.product) } catch {}
    finally { lock(false) }
    await refresh();
  }

  reconcile() {
    const e = this.editor;
    if (!this.live()) { this.jobs = []; return; }
    for (const job of this.jobs) {
      if (!job.sending) continue;
      const {args,actor,digest} = job.sending, {path,revision,requestId} = args;
      const record = e.files.get(path), next = revision + 1;
      const event = e.room.entries.some(row => !row.inherited && row.actor === actor &&
        row.path === path && row.action === args.action && row.revision === next && row.requestId === requestId);
      const result = VroomFiles.receipt(e.room.revision === revision,e.room.revision >= next,
        event,record?.revision === next,record?.bytes === job.file.size && record?.digest === digest);
      job.retry = result === 2 ? job.sending : null;
      job.sending = null;
      if (result === 1) {
        this.remove(job);
        e.stage = path.split('/')[0];
        e.selected = path;
        e.report('Uploaded ' + path + '.');
      } else {
        job.error = result === 2 ? 'Upload not confirmed. Try again.' :
          'The Vroom changed. Review the current file before continuing.';
      }
    }
  }
}

// The editor and the upload list enforce the same content checks before
// calling the versioned writer. The V server validates the input again.
const fileIssue = ['','Choose UTF-8 text of 1 to 4,096 bytes.','Enter file content.',
  'Keep private session links out of files.','Enter valid JSON.'];
function lifecycleContent(path,content,expected,read) {
  const decoded = typeof content === 'string' && !content.includes('\0');
  let json = true;
  if (decoded && path.endsWith('.json')) {
    try { JSON.parse(content) } catch { json = false }
  }
  return VroomFiles.content(expected,read,decoded,Boolean(content?.trim()),
    decoded && (content.includes(key) || /https?:\/\/(?:127\.0\.0\.1|localhost):\d+\/#/i.test(content)),json);
}
