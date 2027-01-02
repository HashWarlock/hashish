module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import json2

// Before calling a plugin which can leave resources behind, journal only
// the identity needed to retire it. The successful item write consumes
// the record. A restart can therefore distinguish cleanup from delivery.
const make_pending_prefix = 'preparing/'

fn (mut v PeopleView) validate_preparation(key string, row map[string]json2.Any) ! {
	id := str_field(row, 'thing')
	if !item_id(id) || key != make_pending_prefix + id || row.len != 2 + int('space' in row) + int('noCleanup' in row)
		|| ('noCleanup' in row && ('space' in row || field(row, 'noCleanup') != json2.Any(true))) || 'thing/' + id in v.docs
		|| v.known(id) || ('space' in row && (field(row, 'space') != json2.Any(true) || !directory_id(id)))
		|| !make_kind_name(str_field(row, 'kind')) {
		return error(unavailable)
	}
	if directory_id(id) && id > v.last { v.last = id }
}

fn (turn MakeTurn) journals() bool {
	return turn.kind.making != none && turn.kind.deleted != none
}

// Called under the directory gate. A recovery driver may never retire an
// in-flight preparation. On process loss only the journal survives.
fn (d &PeopleDirectory) remember_make(mut v PeopleView, turn MakeTurn, ctx context.Context) ! {
	if !turn.journals() { return }
	id := turn.prep.thing
	key := make_pending_prefix + id
	mut settings := d.settings
	if key in v.docs || key in settings.delivering { return error(unavailable) }
	v.docs[key] = make_journal(id, turn.prep.kind)
	v.make_intent = turn.intent
	v.validate()!
	d.publish(v, ctx)!
	settings.delivering[key] = true
}

fn (d &PeopleDirectory) release_make(id string) {
	d.release_server_make(id, false)
}

fn (d &PeopleDirectory) release_server_make(id string, committed bool) {
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	settings.delivering.delete(make_pending_prefix + id)
	settings.claims.preparing.delete(id)
	if committed { d.schedule_item_cleanup(id) }
	settings.claims.wake_first(id)
}

// A failed callback or interrupted acknowledgment keeps the same id for
// retry. Plugins must deduplicate external effects by this id.
fn (d &PeopleDirectory) retire_make(id string, kind string, hook fn (string, context.Context) !, ctx context.Context) ! {
	d.gate.lock()
	live := d.delivery_live(ctx) && make_pending_prefix + id in d.settings.delivering
	d.gate.unlock()
	if !live { return error(unavailable) }
	hook(id, ctx) or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	key := make_pending_prefix + id
	if !d.delivery_live(ctx) || key !in d.settings.delivering { return error(unavailable) }
	mut v := d.question_snapshot()!
	if str_field(v.row(key)!, 'kind') != kind { return error(unavailable) }
	v.docs.delete(key)
	v.validate()!
	d.publish(v, ctx)!
}

pub fn (t TestThings) pending_make_cleanup(ctx context.Context) ![]string {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	v := d.question_snapshot()!
	mut result := []string{}
	for k in sorted_keys(v.docs.keys()) {
		if k.starts_with(make_pending_prefix) && k !in d.settings.delivering {
			result << str_field(field(v.docs, k).as_map(), 'thing')
		}
	}
	return result
}

fn (d &PeopleDirectory) claim_preparation(id string, ctx context.Context) !MakeKind {
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	key := make_pending_prefix + id
	if !item_id(id) || !d.delivery_live(ctx) || key in settings.delivering || id in settings.delivering || settings.request_restore != '' {
		return error(unavailable)
	}
	v := d.question_snapshot()!
	kind := str_field(v.row(key)!, 'kind')
	mut binding := MakeKind{}
	if 'noCleanup' in v.row(key)! {
		binding = MakeKind{ name: kind, deleted: fn (_ string, _ context.Context) ! {} }
	} else if 'space' in v.row(key)! {
		entry := settings.jobs.spaces[kind] or { return error(unavailable) }
		setup := entry.setup or { return error(unavailable) }
		binding = MakeKind{ name: kind, deleted: setup.deleted }
	} else {
		entry := settings.make_catalog.kinds[kind] or { return error(unavailable) }
		binding = entry.kind
	}
	if !contracts.pending_retire(d.delivery_live(ctx), key in v.docs, 'thing/' + id in v.docs || v.known(id),
		key in settings.delivering || id in settings.delivering, binding.deleted != none, settings.request_restore != '') {
		return error(unavailable)
	}
	settings.delivering[key] = true
	return binding
}

// Resolve the trusted hook locally after a cold start. Unknown kinds and
// missing hooks remain pending until the corresponding plugin is bound.
pub fn (t TestThings) retry_make_cleanup(id string, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	k := d.claim_preparation(id, ctx)!
	defer { d.release_make(id) }
	hook := k.deleted or { return error(unavailable) }
	d.retire_make(id, k.name, hook, ctx)!
}
