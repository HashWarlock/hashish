module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2
import os
import sync

const owner_forbidden = 'forbidden'
const owner_invalid = 'invalid'
const owner_unavailable = 'unavailable'
const watched_lists = ['plugins', 'problems', 'failing', 'pageErrors']

// A trusted per-product adapter. Every mutation must check the supplied
// grant and revision again at its commit boundary. Never reenter this
// panel from a callback. Only the authenticated host owns this interface.
pub type PanelBase = fn (operation string, payload string, issued i64) !string

@[heap]
struct PanelReader {
mut:
	epoch i64
	lists map[string]bool
	shown map[string]string
}

@[heap]
struct PanelHub {
	root      string
	principal string
	issued    i64
	owner     fn () i64 @[required]
	base      PanelBase @[required]
	gate      &sync.Mutex = sync.new_mutex()
mut:
	closed  bool
	serial  i64
	pending i64
	token   i64
	epoch   i64
	window  int = 200
	readers map[i64]&PanelReader
	raw     string
	view    PanelView
}

@[noinit]
pub struct OwnerPanel {
	hub &PanelHub
}

@[noinit]
pub struct OwnerView {
	hub &PanelHub
	id  i64
}

pub fn owner_panel(root string, principal string, owner fn () i64, base PanelBase) !OwnerPanel {
	issued := owner()
	if !model.valid_principal(principal) || !os.is_abs_path(root) || os.norm_path(root) != root
		|| !os.is_dir(root) || os.is_link(root) || issued <= 0 {
		return error(owner_forbidden)
	}
	return OwnerPanel{&PanelHub{ root: root, principal: principal, issued: issued, owner: owner, base: base }}
}

fn (mut h PanelHub) clear() {
	h.readers.clear()
	h.pending = 0
	h.token = 0
	h.window = contracts.panel_window(h.window, false, false)
	h.raw = ''
	h.view = PanelView{}
}

fn (mut h PanelHub) stop() {
	h.closed = true
	h.clear()
}

pub fn (panel OwnerPanel) close() {
	mut h := panel.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.stop()
}

fn (mut h PanelHub) live() bool {
	if h.closed { return false }
	if !contracts.control_authority(true, h.issued, h.owner()) {
		h.stop()
		return false
	}
	return true
}

fn (mut h PanelHub) member(id i64) !&PanelReader {
	if !h.live() || !contracts.panel_member(!h.closed, h.issued, h.owner(), id in h.readers) {
		if id in h.readers { h.stop() }
		return error(owner_forbidden)
	}
	return h.readers[id] or { return error(owner_forbidden) }
}

fn (mut h PanelHub) exchange(operation string, payload string) !string {
	if !h.live() { return error(owner_forbidden) }
	reply := h.base(operation, payload, h.issued) or {
		// There may have been a commit. Invalidate all handles on an
		// indeterminate mutation. Never resend the request from here.
		if operation in ['switch', 'apply', 'recheck', 'restart'] { h.stop() }
		return error(owner_unavailable)
	}
	if !h.live() { return error(owner_forbidden) }
	return reply
}

fn (mut h PanelHub) refresh() ! {
	raw := h.exchange('snapshot', '{}')!
	if raw == '' { return error(owner_unavailable) }
	if raw == h.raw { return }
	next := panel_view(raw) or { return error(owner_unavailable) }
	if next.revision < h.view.revision {
		h.stop()
		return error(owner_unavailable)
	}
	h.epoch++
	h.raw = raw
	h.view = next
}

// The kind and subject must come from the authenticated transport.
// Owner sessions of the same subject share one view and one list window.
pub fn (panel OwnerPanel) hold(kind string, principal string) !OwnerView {
	mut h := panel.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	if !contracts.panel_admit(kind == 'person', principal == h.principal, h.live(), h.readers.len) {
		return error(owner_forbidden)
	}
	if h.readers.len == 0 { h.exchange('recordBases', '{}')! }
	h.refresh()!
	h.serial++
	id := h.serial
	h.readers[id] = &PanelReader{}
	return OwnerView{h, id}
}

pub fn (v OwnerView) release() {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.readers.delete(v.id)
	if v.id == h.pending {
		h.pending = 0
		h.token = 0
	}
	if h.readers.len == 0 { h.clear() }
}

pub fn (v OwnerView) watch(name string, active bool) ! {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	mut reader := h.member(v.id)!
	if name !in watched_lists { return error(owner_invalid) }
	reader.epoch = -1
	if active {
		reader.lists[name] = true
	} else {
		reader.lists.delete(name)
		reader.shown.delete(name)
	}
}

// This object's demand only. The separate source controller has its own
// discovery subscription, independent of the panel's last holder.
pub fn (panel OwnerPanel) interests() map[string]int {
	mut h := panel.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	if !h.live() || h.readers.len == 0 { return map[string]int{} }
	mut active := map[string]bool{}
	for _, reader in h.readers {
		for name, _ in reader.lists { active[name] = true }
	}
	mut out := map[string]int{}
	for key in ['marks', 'discovery', 'failures', 'applied', 'owed', 'projection', 'lastApply',
		'policy', 'pageErrors'] {
		core := key !in ['applied', 'pageErrors']
		rows := 'plugins' in active && key !in ['policy', 'lastApply', 'pageErrors']
		extra := (key == 'discovery' && 'problems' in active) || (key == 'failures' && 'failing' in active)
			|| (key == 'pageErrors' && 'pageErrors' in active)
		out[key] = contracts.panel_observers(h.readers.len > 0, core, rows, extra)
	}
	return out
}

pub fn (v OwnerView) more() ! {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	reader := h.member(v.id)!
	if 'plugins' !in reader.lists { return error(owner_invalid) }
	h.window = contracts.panel_window(h.window, true, true)
	h.epoch++
}

// Deliver the initial state, then only the members whose value changed.
// A lost transport must reacquire a view for a fresh initial state.
pub fn (v OwnerView) poll() !string {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	mut reader := h.member(v.id)!
	h.refresh()!
	// A byte-identical base and the same subscriptions need no new
	// projection. An epoch is local to this panel, never a grant.
	if reader.epoch == h.epoch { return '{}' }
	values := h.view.members(reader.lists, h.window)
	mut next := map[string]string{}
	mut changed := map[string]json2.Any{}
	for key, value in values {
		digest := model.digest(value)
		next[key] = digest
		if contracts.panel_emit(!h.closed, key !in watched_lists || key in reader.lists, key in reader.shown,
			reader.shown[key] == digest) {
			changed[key] = value
		}
	}
	if !h.live() { return error(owner_forbidden) }
	reader.epoch = h.epoch
	reader.shown = next
	return model.encode(changed)
}

pub fn (v OwnerView) call(name string, text string) !string {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.member(v.id)!
	args := source_body(text) or { return error(owner_invalid) }
	h.refresh()!
	result := match name {
		'changes', 'plugin-list', 'apply' {
			if args.as_map().len != 0 { return error(owner_invalid) }
			if name == 'apply' {
				h.apply_now('apply', args)!
			} else if name == 'changes' {
				h.view.changes()
			} else {
				h.view.plugin_list()
			}
		}
		'recheck' {
			if args.as_map().len != 2 || !failure_label(source_text(args, 'plugin')) || !source_safe_text(source_text(args, 'root')) {
				return error(owner_invalid)
			}
			h.apply_now('recheck', args)!
		}
		'details', 'file', 'topics' { h.document(name, args)! }
		'switch', 'plugin-switch' { h.switch_now(args, name == 'plugin-switch')! }
		else { return error(owner_invalid) }
	}
	if !h.live() { return error(owner_forbidden) }
	return model.encode(result)
}

fn (mut h PanelHub) apply_now(name string, args json2.Any) !json2.Any {
	previous := h.view.last
	mut data := args.as_map().clone()
	data['revision'] = json2.Any(h.view.revision)
	outcome := source_body(h.exchange(name, model.encode(data))!) or {
		h.stop()
		return error(owner_unavailable)
	}
	seq := source_value(outcome, 'seq')
	h.refresh() or {
		h.stop()
		return error(owner_unavailable)
	}
	if !source_uint(seq) || seq.i64() > 2147483647 || !contracts.panel_record(h.live(), previous, seq.int(), h.view.last) {
		h.stop()
		return error(owner_unavailable)
	}
	if name == 'recheck' {
		return {
			'kind': json2.Any('applied')
			'seq':  seq
		}
	}
	return {
		'seq': seq
	}
}

// Only the transport retains this ticket. A successful wire reply is {}.
// Call finish_restart exactly once after attempting to send that reply.
pub fn (v OwnerView) prepare_restart() !i64 {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.member(v.id)!
	h.refresh()!
	if !h.view.supervised {
		return error('unavailable: control: no supervisor would start the server again')
	}
	if h.pending != 0 { return error(owner_unavailable) }
	answer := source_body(h.exchange('startCheck', '{}')!)!
	kind := source_kind(answer)
	problems := model.string_list(answer.as_map(), 'problems')
	if kind in ['policy', 'unbuilt'] {
		reason := if kind == 'policy' {
			'the device policy has a problem the start would refuse'
		} else {
			'the server would not start on the checkout as it is'
		}
		return error('unavailable: control: not restarted: ' + reason + '; it keeps running.\n' + problems.map('- ' + it).join('\n'))
	}
	if !contracts.panel_prepare(h.live(), h.view.supervised, kind == 'ready' && answer.as_map().len == 1, problems.len, h.pending != 0) {
		return error(owner_unavailable)
	}
	h.serial++
	h.token = h.serial
	h.pending = v.id
	return h.token
}

pub fn (v OwnerView) finish_restart(token i64, sent bool) ! {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.member(v.id)!
	deliver := contracts.panel_restart(h.live(), v.id, h.pending, token, h.token, sent)
	if h.pending != v.id || h.token != token || token <= 0 { return error(owner_invalid) }
	h.pending = 0
	h.token = 0
	if deliver { h.exchange('restart', '{}')! }
}
