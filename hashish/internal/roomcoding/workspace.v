module roomcoding

import encoding.base64
import hashish.internal.contracts
import hashish.internal.model
import json2

pub fn (p Workspace) project() !Project {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	b := r.binding
	if !r.active() || !b.ok(b.address('', r.state.project.defaults), 'project', b.id) {
		return error(unavailable)
	}
	return r.state.project
}

pub fn (p Workspace) edit(request string, expected int, settings Defaults) !Project {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	b := r.binding
	if !label(request) || !r.active() || !b.ok(b.address('', r.state.project.defaults), 'edit', b.id) {
		return error(unavailable)
	}
	normalized, pin := b.place(settings)!
	if request !in r.state.receipts && !contracts.coding_edit(r.state.project.revision, expected,
		true, b.offered(b.address('', normalized))) {
		return error(unavailable)
	}
	r.publish(Event{ op: 'edit', request: request, expected: expected, settings: normalized, pin: pin })!
	return r.state.project
}

// A retry binds the original *choice*, even if project defaults have
// changed. A different request must observe the current defaults.
fn (p Workspace) issue(request string, input Start) !(View, bool) {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	b := r.binding
	if !r.active() || !label(request) || input.project != b.id || input.files.len > 8
		|| !valid_prompt(input.prompt) || input.folder.len > 4096 || input.model.len > 128 {
		return error(unavailable)
	}
	files := input.files.clone()
	prepare(files)!
	original := model.sha(json2.encode(Start{ ...input, files: files }))
	if prior := r.state.sessions[request] {
		if prior.original != original || !b.check(prior, 'start', '') { return error(unavailable) }
		return prior.view(), false
	}
	project := r.state.project
	base := project.defaults
	selected := if input.model != '' {
		input.model
	} else if base.model != '' {
		base.model
	} else {
		b.host.models[0] or { '' }
	}
	folder := if input.folder == '' { base.folder } else { input.folder }
	normalized, pin := b.place(Defaults{ ...base, model: selected, folder: folder })!
	a := b.address(request, normalized)
	grant := b.host.grant(a, 'start', '')
	screen := contracts.coding_screen(!grant.member, !grant.live, false, grant.make, grant.approved,
		true, grant.make, false, false, false, false)
	if !b.permitted(grant, 'start', false) { return error(unavailable) }
	match contracts.coding_start(screen, input.revision == project.revision,
		selected != '', b.offered(a), r.state.sessions.len) {
		1 { return error('Choose a model to start') }
		2 {}
		else { return error(unavailable) }
	}
	settings := Defaults{
		...normalized
		shared: contracts.coding_share(base.shared, project.private_project,
			input.restricted, grant.share)
	}
	r.publish(Event{
		op:       'start'
		request:  request
		session:  request
		expected: input.revision
		settings: settings
		pin:      pin
		data:     input.prompt
		files:    files
		original: original
		hold:     files.len == 0 && !b.ok(b.address(request, settings), 'send', '')
	})!
	return r.state.get(request)!.view(), true
}

pub fn (p Workspace) start(request string, input Start) !View {
	row, _ := p.issue(request, input)!
	return row
}

// Hand ownership to the session before checking whether the start
// screen is still visible. Navigation is advisory and never replayed.
pub fn (p Workspace) launch(request string, input Start, visible fn () bool, show fn (string)) !View {
	_, created := p.issue(request, input)!
	if created && visible() {
		p.view(request)!
		show(request)
	}
	return p.view(request)!
}

fn (p Workspace) change(e Event) !View {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if !label(e.request) || !label(e.session) || e.name.len > 128 || (e.op == 'send'
		&& !valid_prompt(e.data)) {
		return error(unavailable)
	}
	if e.op == 'upload' {
		s := r.state.get(e.session)!
		r.publish(Event{ ...e, hold: !r.binding.ok(s.address, 'send', '') })!
	} else {
		r.publish(e)!
	}
	return r.state.get(e.session)!.view()
}

pub fn (p Workspace) send(request string, id string, text string) !View {
	return p.change(Event{ op: 'send', request: request, session: id, data: text })!
}

pub fn (p Workspace) upload(request string, id string, name string, data []u8) !View {
	if data.len > 65536 { return error(unavailable) }
	return p.change(Event{ op: 'upload', request: request, session: id, name: name, data: base64.encode(data) })!
}

pub fn (p Workspace) upload_failed(request string, id string, name string) !View {
	return p.change(Event{ op: 'failure', request: request, session: id, name: name })!
}

pub fn (p Workspace) resume(request string, id string) !View {
	return p.change(Event{ op: 'resume', request: request, session: id })!
}

pub fn (p Workspace) view(id string) !View {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	s := r.state.get(id)!
	if !r.active() || !r.binding.check(s, 'view', '') { return error(unavailable) }
	return s.view()
}

pub fn (p Workspace) answer(id string, request string) !string {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	s := r.state.get(id)!
	if !r.active() || !r.binding.check(s, 'answer', request) { return error(unavailable) }
	return s.turn.answer(request) or { return error(unavailable) }
}

pub fn (p Workspace) file(id string, name string) ![]u8 {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	s := r.state.get(id)!
	if !r.active() || !r.binding.check(s, 'read_upload', name) { return error(unavailable) }
	data := s.bytes[name] or { return error(unavailable) }
	return base64.decode(data)
}
