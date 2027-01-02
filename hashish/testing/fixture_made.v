module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import json2

// The item and its obligation to run made are one Chord commit. Keep
// the original workspace even when the item later changes home.
pub struct MadeTask {
pub:
	thing     string
	workspace string
	attempts  int
}

fn (v &PeopleView) made_task(key string) !MadeTask {
	row := v.row(key)!
	if 'of' in row {
		call := v.pending_call(key, row)!
		return MadeTask{call.thing, call.workspace, call.attempts}
	}
	id := str_field(row, 'thing')
	at := str_field(row, 'workspace')
	attempts := people_time(field(row, 'attempts'))!
	if key != 'made/' + id || !item_id(id) || !label(at) || attempts > 2147483647 || row.len != 3
		|| (v.row_kind(id) != 'test.seeded' && 'makeRequest' !in v.row('thing/' + id)! && 'retire' !in v.row('thing/' + id)!) || !v.live_place(v.item_home(id)) {
		return error(unavailable)
	}
	return MadeTask{id, at, int(attempts)}
}

fn (v &PeopleView) made_snapshot() !string {
	mut rows := []json2.Any{}
	for key in sorted_keys(v.docs.keys()) {
		if !key.starts_with('made/') { continue }
		task := v.made_task(key)!
		mut row := {
			'thing':    json2.Any(task.thing)
			'attempts': task.attempts
		}
		if task.attempts > 0 {
			detail := str_field(v.row(key)!, 'error')
			row['error'] = if detail == '' { 'made failed' } else { detail }
		}
		rows << json2.Any(row)
	}
	return json2.encode(rows)
}

fn (d &PeopleDirectory) claim_made(id string, ctx context.Context) !MadeTask {
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	live := !d.registry.closed && d.host.live() && d.host.tree.intact()
	key := 'made/' + id
	if !contracts.made_claim(live, key in settings.cache, id in settings.delivering, thing_cancelled(ctx)) {
		return error(unavailable)
	}
	v := d.load(false)!
	if 'of' in v.row(key)! { return error(unavailable) }
	task := v.made_task(key)!
	settings.delivering[id] = true
	return task
}

fn (d &PeopleDirectory) settle_made(task MadeTask, succeeded bool, ctx context.Context) ! {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() { return error(unavailable) }
	mut v := d.load(false)!
	key := 'made/' + task.thing
	current := key in v.docs && v.made_task(key)! == task
	match contracts.made_settle(task.thing in d.settings.delivering, current, thing_cancelled(ctx), succeeded) {
		1 {
			mut row := v.row(key)!.clone()
			row['attempts'] = contracts.made_failure_count(task.attempts)
			v.docs[key] = json2.Any(row)
		}
		2 { v.docs.delete(key) }
		else { return error(unavailable) }
	}
	v.validate()!
	d.publish(v, ctx)!
}

// Deliver one pending test hook without a host lease or directory lock.
// A crash before acknowledgement may repeat it, so use the item ID to
// deduplicate external effects. Callback error text stays out of storage.
pub fn (t TestThings) deliver_made(id string, hook fn (MadeTask, context.Context) !, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	task := d.claim_made(id, ctx)!
	d.run_made(task, hook, ctx)!
}

fn (d &PeopleDirectory) run_made(task MadeTask, hook fn (MadeTask, context.Context) !, ctx context.Context) ! {
	id := task.thing
	defer {
		d.gate.lock()
		mut settings := d.settings
		settings.delivering.delete(id)
		d.schedule_item_cleanup(id)
		settings.claims.wake_first(id)
		d.gate.unlock()
	}
	hook(task, ctx) or {
		d.settle_made(task, false, ctx)!
		return error(unavailable)
	}
	d.settle_made(task, true, ctx)!
}
