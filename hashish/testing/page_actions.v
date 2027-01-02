module testing

import hashish.internal.model
import hashish.internal.roomplugins
import json2

fn (lease &RootLease) read_value(script roomplugins.PageScript) !roomplugins.PageValue {
	key := script.plugin + '\x00' + script.digest
	return lease.values[key] or { roomplugins.PageValue{} }
}

fn (page MountedWeb) public(value string) bool {
	instance := page.client.state.host.instance
	instance.gate.lock()
	defer { instance.gate.unlock() }
	return instance.active && public_text(value, instance.issued.keys())
}

// Drive a form through the same validation and transition as the map.
// Answers in a fixture are private to this signed-in page and release.
// A stale event is not automatically replayed against a new projection.
pub fn (page MountedWeb) submit(handle string, action string, fields map[string]string) ! {
	mut instance := page.client.state.host.instance
	instance.enter()!
	defer { instance.work.done() }
	mut lease := page.lease
	lease.enter()!
	defer { lease.finish() }
	edition, _ := page.plugins.catalog()!
	page.commit_submission(edition, handle, action, fields)!
}

// Called only with the root lease held by this operation.
fn (page MountedWeb) commit_submission(edition i64, handle string, action string, fields map[string]string) ! {
	mut lease := page.lease
	allowed := fn [page, edition] () bool { return page.live(edition) }
	if !allowed() || fields.len > 8 { return error(unavailable) }
	mut data := map[string]json2.Any{}
	for key, value in fields {
		if key.len > 64 || value.len > 1024 { return error(unavailable) }
		data[key] = value
	}
	args := {
		'handle': json2.Any(handle)
		'action': json2.Any(action)
		'fields': json2.Any(data)
	}
	if !page.public(model.encode(args)) { return error(unavailable) }
	change := lease.page.prepare_change(edition, args, lease.read_value, allowed) or { return error(unavailable) }
	stored := lease.read_value(change.script)!
	if !lease.page.change_current(change, edition, stored, allowed()) || !page.public(change.next.state) {
		return error(unavailable)
	}
	// Serialize the final publication check against replacement and
	// close. No component callbacks execute inside this critical section.
	key := change.script.plugin + '\x00' + change.script.digest
	hub := page.plugins.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	lease.gate.lock()
	defer { lease.gate.unlock() }
	if !hub.active || hub.edition != edition || lease.closed || !mounted_user(page.client, page.user)
		|| (key !in lease.values && lease.values.len >= 256) {
		return error(unavailable)
	}
	lease.values[key] = change.next
	lease.page.consume(change)
	lease.panes = none
}
