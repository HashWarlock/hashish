module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2
import os
import rand
import sync

// The host, never a request field, binds the viewer and their current
// generation. Grant callbacks are read-only and must not reenter the host.
@[heap]
struct ProductViewer {
	product   string
	principal string
	issued    i64
	current   fn () i64 @[required]
	gate      &sync.Mutex = sync.new_mutex()
mut:
	closed bool
	busy   bool
}

fn (v &ProductViewer) open() bool {
	v.gate.lock()
	defer { v.gate.unlock() }
	return !v.closed
}

fn (v &ProductViewer) live() bool {
	return contracts.product_page_person(v.open(), true, v.issued, v.current())
}

@[heap]
struct ProductMount {
	base   &DeploymentState
	viewer &ProductViewer
	panes  string = rand.uuid_v4()
mut:
	page   PageRoot
	serial u64
}

@[noinit]
pub struct ProductPage {
	mount &ProductMount
}

// Only an authenticated person's host can supply the viewer callback.
// A non-owner can read approved components without gaining report rights.
pub fn (h PluginDeployment) mount_page(product string, principal string, current fn () i64, allow PageGrant, load ComponentLoader) !ProductPage {
	mut s := h.state
	issued := current()
	valid := model.valid_principal(principal)
	same := s.scope == model.sha('deployment\x00' + product)
	if !contracts.product_page_person(valid, same, issued, current()) {
		return error(report_denied)
	}
	viewer := &ProductViewer{ product: product, principal: principal, issued: issued, current: current }
	page := page_root(fn [viewer, allow] (script PageScript) i64 {
		if !viewer.live() { return 0 }
		epoch := allow(script)
		return contracts.product_page_script(viewer.open(), viewer.live(), epoch)
	}, load)
	mount := &ProductMount{ base: s, viewer: viewer, page: page }
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !s.faults.started || s.stage != 0 || s.pages.len >= 64 { return error(report_denied) }
	s.pages << mount
	return ProductPage{mount}
}

pub fn (p ProductPage) matches(root string, product string, principal string) bool {
	state := p.mount
	return state.viewer.principal == principal && state.viewer.product == product
		&& os.real_path(root) == os.real_path(state.base.root)
}

fn (p ProductPage) enter() ! {
	mut v := p.mount.viewer
	v.gate.lock()
	defer { v.gate.unlock() }
	if v.closed || v.busy { return error(report_denied) }
	v.busy = true
}

fn (p ProductPage) finish() {
	mut v := p.mount.viewer
	v.gate.lock()
	release := contracts.product_page_dispose(v.closed, v.busy, true)
	v.busy = false
	v.gate.unlock()
	if release {
		mut state := p.mount
		state.page.close()
	}
}

// Do not run component cleanup while holding a session or deployment
// mutex. A callback can close its own page, including during setup.
pub fn (p ProductPage) close() {
	mut v := p.mount.viewer
	v.gate.lock()
	already := v.closed
	release := contracts.product_page_dispose(v.closed, v.busy, false)
	v.closed = true
	v.gate.unlock()
	if already { return }
	mut base := p.mount.base
	base.gate.lock()
	for i, pending in base.pages {
		if pending == p.mount {
			base.pages.delete(i)
			break
		}
	}
	base.gate.unlock()
	if release {
		mut state := p.mount
		state.page.close()
	}
}

fn (p ProductPage) publication() !(int, PageSet) {
	s := p.mount.base
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !s.faults.started { return error(report_denied) }
	if s.stage != 0 { return -1, PageSet{} }
	mut names := s.web.running.keys()
	names.sort()
	mut scripts := []PageScript{}
	for key in names { scripts << PageScript{key, s.web.running[key].digest} }
	return s.journal.seq, PageSet{true, scripts}
}

// The owner receives normalized diagnostics on the existing control
// channel. A reader sees only text from successful components.
fn (p ProductPage) confirm(seq int, failed []FailedPlugin) ! {
	state := p.mount
	granted := state.page.forms_current()
	person := state.viewer.live()
	mut s := state.base
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !contracts.product_page_release(person, granted, s.faults.started && state.viewer.open(), s.stage, seq, s.journal.seq) {
		return error(report_denied)
	}
	if failed.len > 0 && state.viewer.principal == s.principal {
		news := s.faults.page_failed(failed, s.grant, ReportAccess{true, true, true, s.owner()})!
		if news.len > 0 { s.advance()! }
	}
}

// The map reads a fresh, complete projection. A racing reload, close or
// grant change invalidates the old root before any parts are returned.
@[noinit]
pub struct ProductFrame {
	mount  &ProductMount
	serial u64
	seq    int
	parts  []json2.Any
}

pub fn (p ProductPage) render_frame() !ProductFrame {
	return p.render_for(true)!
}

pub fn (p ProductPage) render_for(writable bool) !ProductFrame {
	p.enter()!
	defer { p.finish() }
	mut accepted := false
	defer { if !accepted { p.close() } }
	mut state := p.mount
	if !state.viewer.live() { return error(report_denied) }
	seq, set := p.publication()!
	state.serial++
	if seq < 0 {
		accepted = true
		return ProductFrame{state, state.serial, seq, []json2.Any{}}
	}
	frame := state.page.refresh(set)!
	// Even a read-only frame must match the signed-in product and
	// person of every bound domain component.
	for item in state.page.installed {
		if bound := p.form_source(item.script) {
			if !p.matches(bound.root, bound.product, bound.principal) { return error(report_denied) }
		}
	}
	mut parts := frame.public_parts()!
	forms := state.page.publish_forms(i64(seq), writable, p.read_form)!
	if forms.len > 0 {
		for i, part in parts {
			mut data := part.as_map().clone()
			if form := forms[model.str_field(data, 'plugin')] {
				data['form'] = form
				parts[i] = data
			}
		}
		if model.encode(parts).len > 65536 { return error(report_denied) }
	}
	p.confirm(seq, frame.failed)!
	accepted = true
	return ProductFrame{state, state.serial, seq, parts}
}

// Revalidate after other products have rendered and the map has checked
// sign-in again. A paint on a different tab invalidates an older frame.
pub fn (frame ProductFrame) release() ![]json2.Any {
	if frame.seq < 0 { return []json2.Any{} }
	page := ProductPage{frame.mount}
	page.enter()!
	defer { page.finish() }
	if frame.mount.serial != frame.serial { return error(report_denied) }
	page.confirm(frame.seq, []) or {
		page.close()
		return error(report_denied)
	}
	return frame.parts.clone()
}

pub fn (p ProductPage) refresh() ![]json2.Any {
	frame := p.render_frame()!
	return frame.parts.clone()
}
