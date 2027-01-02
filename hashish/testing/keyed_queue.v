module testing

import context
import crypto.sha1
import encoding.hex
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { str_field, valid_uuid }
import rand

// RFC 9562 UUIDv5 for compatibility with Pi's stored selections.
// This is an identity, never a credential or an authorization decision.
pub fn thing_id_for(pi string, kind string, key string) !string {
	if !valid_uuid(pi.to_lower()) || !make_kind_name(kind) || !utf8.validate_str(key) {
		return error('invalid/args')
	}
	mut input := hex.decode(pi.replace('-', ''))!
	input << kind.bytes()
	input << u8(10)
	input << key.bytes()
	mut value := sha1.sum(input)
	value[6] = (value[6] & 15) | 80
	value[8] = (value[8] & 63) | 128
	id := value[..16].hex()
	return [id[..8], id[8..12], id[12..16], id[16..20], id[20..]].join('-')
}

fn derived_thing(id string) bool {
	return valid_uuid(id) && id[14] == `5` && id[19] in [`8`, `9`, `a`, `b`]
}

fn item_id(id string) bool {
	return directory_id(id) || derived_thing(id)
}

// A human-readable root label is local to the test host. Its persisted
// machine UUID supplies the namespace in that case.
fn (v &PeopleView) root_uuid() string {
	return if valid_uuid(v.config.pi.to_lower()) { v.config.pi } else { v.machine }
}

pub fn (t TestThings) thing_id_for(kind string, key string, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	v := d.question_snapshot()!
	return thing_id_for(v.root_uuid(), kind, key)!
}

struct MakeClaim {
	id    string
	token string
	epoch u64
	wake  chan bool = chan bool{cap: 1}
}

struct MakeQueues {
mut:
	by_item   map[string][]MakeClaim
	preparing map[string]bool
	waits     u64
}

// All queue operations run under PeopleDirectory.gate. A wake is only
// a hint. The owner always re-reads the row and checks its ticket.
fn (ticket MakeClaim) notify() {
	select {
		ticket.wake <- true {
		}
		else {
		}
	}
}

fn (ticket MakeClaim) wait(ctx context.Context) ! {
	mut scope := ctx
	done := scope.done()
	select {
		_ := <-done {
			return error(unavailable)
		}
		_ := <-ticket.wake {
		}
	}
}

fn (q &MakeQueues) wake_all() {
	for _, line in q.by_item {
		for ticket in line { ticket.notify() }
	}
}

fn (q &MakeQueues) wake_first(id string) {
	line := q.by_item[id] or { return }
	if line.len > 0 { line[0].notify() }
}

fn (d &PeopleDirectory) join_make(input ServerMake, ctx context.Context) !MakeClaim {
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.settings.request_restore != '' { return error(unavailable) }
	mut v := d.question_snapshot()!
	id := if key := input.key { thing_id_for(v.root_uuid(), input.kind, key)! } else { v.new_id()! }
	if d.config.radius && (input.kind in [radius_account, 'pi.radius.models']
		|| (input.kind == 'pi.mcp.server' && (id == v.radius_id(radius_targets[0])
			|| str_field(thing_args(input.input)!, 'source') == 'pi.radius'))) {
		return error('forbidden/sourceFixed')
	}
	mut settings := d.settings
	ticket := MakeClaim{ id: id, token: rand.uuid_v4(), epoch: settings.restore_epoch }
	settings.claims.by_item[id] << ticket
	return ticket
}

fn (d &PeopleDirectory) drop_make(ticket MakeClaim) {
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	mut line := settings.claims.by_item[ticket.id] or { return }
	for i, entry in line {
		if entry.token != ticket.token { continue }
		handoff := contracts.keyed_handoff(i, line.len)
		line.delete(i)
		if line.len == 0 {
			settings.claims.by_item.delete(ticket.id)
		} else {
			settings.claims.by_item[ticket.id] = line
			if handoff { line[0].notify() }
		}
		return
	}
}

fn (d &PeopleDirectory) make_position(ticket MakeClaim, ctx context.Context) int {
	line := d.settings.claims.by_item[ticket.id] or { return 0 }
	for i, entry in line {
		if entry.token == ticket.token {
			return contracts.keyed_claim(d.delivery_live(ctx) && ticket.epoch == d.settings.restore_epoch && d.settings.request_restore == '', thing_cancelled(ctx), i, line.len)
		}
	}
	return 0
}

pub struct KeyedActivity {
pub:
	waits     u64
	claims    int
	queued    int
	preparing int
	retiring  int
}

pub fn (t TestThings) keyed_activity(ctx context.Context) !KeyedActivity {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	q := d.settings.claims
	mut queued := 0
	for _, line in q.by_item { queued += line.len - 1 }
	active := d.settings.delivering.keys().filter(it.starts_with(make_pending_prefix) && derived_thing(it.all_after('/'))).len
	return KeyedActivity{q.waits, q.by_item.len, queued, q.preparing.len, active - q.preparing.len}
}

// The removal and journal are already durable. Mark the job before
// another caller can see the empty slot. Never wait on a plugin under
// the writer. Failed cleanup remains available through retry_make_cleanup.
fn (d &PeopleDirectory) schedule_item_cleanup(id string) {
	mut settings := d.settings
	key := make_pending_prefix + id
	record := settings.cache[key] or { return }
	name := str_field(record.as_map(), 'kind')
	entry := settings.make_catalog.kinds[name] or { return }
	if !contracts.keyed_cleanup('thing/' + id !in settings.cache, str_field(record.as_map(), 'thing') == id,
		entry.kind.deleted != none, settings.request_restore != '', key in settings.delivering, id in settings.delivering) {
		return
	}
	settings.delivering[key] = true
	spawn d.finish_item_cleanup(id, entry.kind)
}

fn (d &PeopleDirectory) finish_item_cleanup(id string, kind MakeKind) {
	defer { d.release_make(id) }
	run := kind.deleted or { return }
	d.retire_make(id, kind.name, run, context.background()) or { return }
}
