module roomregistry

import hashish.internal.contracts
import json2
import sync

fn (mut c Core) permission(entry Entry, held ?Lease) !Lease {
	_, fresh := c.authorized_view(entry, held)!
	return fresh
}

// Keep the winner table and its approval together. A page rechecking its
// target and app can consume this exact table for one side of a draw.
fn (mut c Core) authorized_view(entry Entry, held ?Lease) !(View, Lease) {
	c.enter()!
	defer { c.leave() }
	view := c.snapshot()!
	mut current := i64(0)
	for candidate in view.entries {
		if candidate.owner == entry.owner && candidate.place == entry.place
			&& candidate.item == entry.item {
			current = candidate.ticket
			break
		}
	}
	if !contracts.page_entry_live(entry.instance != '', entry.instance == c.instance,
		entry.ticket, current) { return error(refused) }
	check := Check{ ...c.scope, action: 'invoke', owner: entry.owner, items: copy_items([entry.item]) }
	fresh := c.begin(check)!
	prior := held or { fresh }
	if !contracts.facet_invoke(c.allowed(prior), current != 0, entry.ticket, current,
		prior.grant.generation, fresh.grant.generation) {
		return error(refused)
	}
	return view, fresh
}

// The trusted host supplies the native dispatch function. Resolve the key
// against the winning table again after the call before releasing output.
// The host must also check any effect at its own commit boundary.
pub fn (r Registry) command(key string, run fn (Entry) !json2.Any) !json2.Any {
	if r.core.scope.kind !in [.commands, .server_commands] { return error(refused) }
	view := r.read()!
	for entry in view.entries {
		if entry.item.key != key { continue }
		return r.invoke_entry(entry, run)
	}
	return error(refused)
}

fn (r Registry) invoke_entry(entry Entry, run fn (Entry) !json2.Any) !json2.Any {
	mut c := r.core
	lease := c.permission(entry, none)!
	answer := run(entry) or { return error(refused) }
	c.permission(entry, lease)!
	return answer
}

pub type End = fn () !

pub struct Hook {
pub:
	end ?End
}

struct Disposer {
	owner Owner
	end   End @[required]
}

@[heap]
struct Links {
	gate &sync.Mutex = sync.new_mutex()
mut:
	ends []Disposer
}

@[noinit]
pub struct Link {
	links &Links
pub:
	failed []Owner
}

// Open each eligible hook independently. Only disposers live as long as
// the link. Never retain the request, an opening error or a registry view.
pub fn (r Registry) open_link(start fn (Entry) !Hook) !Link {
	mut c := r.core
	if c.scope.kind != .link_opened { return error(refused) }
	view := r.read()!
	mut links := &Links{}
	mut failed := []Owner{}
	for entry in view.entries {
		lease := c.permission(entry, none) or {
			failed << entry.owner
			continue
		}
		hook := start(entry) or {
			failed << entry.owner
			continue
		}
		mut valid := true
		c.permission(entry, lease) or {
			valid = false
			failed << entry.owner
		}
		action := contracts.facet_hook(true, hook.end != none, valid)
		if end := hook.end {
			if action == 1 {
				links.ends << Disposer{entry.owner, end}
			} else if action == 2 {
				end() or {}
			}
		}
	}
	return Link{links, failed}
}

// Detach before invoking any callbacks, including a reentrant close.
pub fn (l Link) close() []Owner {
	mut links := l.links
	links.gate.lock()
	ends := links.ends.clone()
	links.ends.clear()
	links.gate.unlock()
	mut failed := []Owner{}
	for disposer in ends {
		disposer.end() or { failed << disposer.owner }
	}
	return failed
}
