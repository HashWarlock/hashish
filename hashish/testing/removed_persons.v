module testing

// Pi things/persons-removed.ts (MIT, docs/vroom/PI-LICENSE).
// Keep one private outbox record in the same Chord object as the people
// it removes. Only identifiers and delivery counters cross a restart.
import context
import hashish.internal.contracts
import hashish.internal.model { field, sha, str_field, strings_any, valid_digest, valid_uuid }
import json2
import rand

const removal_prefix = 'signOut/'

struct RemovalRow {
	key    string
	people []string
mut:
	attempts int
	crashes  int
	running  string
	paused   string
	table    string
}

fn (mut v PeopleView) record_removals() ! {
	mut ids := v.retired.clone()
	ids.sort()
	key := removal_prefix + rand.uuid_v4()
	if key in v.docs { return error(unavailable) }
	v.put_removal(RemovalRow{ key: key, people: ids })
}

fn (mut v PeopleView) put_removal(batch RemovalRow) {
	v.docs[batch.key] = json2.Any({
		'people':   json2.Any(strings_any(batch.people))
		'attempts': batch.attempts
		'crashes':  batch.crashes
		'running':  batch.running
		'paused':   batch.paused
		'table':    batch.table
	})
}

fn (v &PeopleView) removal_row(key string) !RemovalRow {
	row := v.row(key)!
	raw := field(row, 'people')
	if row.len != 6 || !key.starts_with(removal_prefix) || !valid_uuid(key[removal_prefix.len..])
		|| raw !is []json2.Any || field(row, 'running') !is string || field(row, 'paused') !is string
		|| field(row, 'table') !is string {
		return error(unavailable)
	}
	mut people := []string{}
	for value in raw.as_array() {
		if value !is string || !directory_id(value.str()) || 'person/' + value.str() in v.docs
			|| (people.len > 0 && value.str() <= people.last()) {
			return error(unavailable)
		}
		people << value.str()
	}
	paused := str_field(row, 'paused')
	running := str_field(row, 'running')
	table := str_field(row, 'table')
	crashes := people_time(field(row, 'crashes'))!
	attempts := people_time(field(row, 'attempts'))!
	if people.len !in 1 .. 4097 || attempts > max_int || crashes > 4 || (running == '' && crashes != 0)
		|| (running != '' && !valid_uuid(running)) || (paused == '' && table != '')
		|| (paused != '' && (!valid_uuid(paused) || running != '' || attempts != 0 || !valid_digest(table))) {
		return error(unavailable)
	}
	return RemovalRow{key, people, int(attempts), int(crashes), running, paused, table}
}

// Use the same step value to re-publish unchanged code. A new step is a
// new contribution even if the plugin and type strings are unchanged.
@[noinit]
pub struct RemovedStep {
	topic string
	id    string
	run   fn ([]string, context.Context) ! @[required]
}

pub fn removed_step(topic string, run fn ([]string, context.Context) !) !RemovedStep {
	if topic != '' && !label(topic) { return error(unavailable) }
	return RemovedStep{topic, rand.uuid_v4(), run}
}

struct RemovalDelay {
	millis int
	due    i64
}

@[heap]
struct RemovalRegistry {
mut:
	active    map[string]string
	steps     map[string]RemovedStep
	revisions map[string]int
	delays    map[string]RemovalDelay
	reports   []ThingJobReport
	now       i64
}

fn (mut r RemovalRegistry) clear() {
	r.steps.clear()
	r.active.clear()
	r.delays.clear()
	r.revisions.clear()
	r.reports.clear()
}

fn (r &RemovalRegistry) signature() string {
	mut keys := r.steps.keys()
	keys.sort()
	mut ids := []string{}
	for key in keys {
		step := r.steps[key] or { continue }
		ids << key + '=' + step.id
	}
	return sha(ids.join('|'))
}

@[noinit]
pub struct RemovedJobs {
	d &PeopleDirectory
}

// Like ThingJobs, this is a privileged test-host API with a manual clock.
// Handles belong to the current server. Restart requires binding new code.
pub fn (t TestThings) removed_jobs() !RemovedJobs {
	d := t.service.directory or { return error(unavailable) }
	if !d.host.allows_hooks('pi.things') { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() { return error(unavailable) }
	return RemovedJobs{d}
}

// Replace one approved plugin's contributions together. No guest, worker
// or on-disk row can name an executable or supply a callback.
pub fn (j RemovedJobs) reload(owner string, expected int, steps []RemovedStep) !int {
	d := j.d
	if !label(owner) || steps.len > 64 || !d.host.allows_hooks(owner) { return error(unavailable) }
	mut fresh := map[string]RemovedStep{}
	for step in steps {
		key := owner + ' ' + step.topic
		if !valid_uuid(step.id) || key in fresh { return error(unavailable) }
		fresh[key] = step
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	mut r := d.removals
	next := contracts.thing_hook_edit(!d.registry.closed && d.host.live(), true, expected, r.revisions[owner], true)
	if next == 0 { return error(unavailable) }
	for key in r.steps.keys() {
		if key.starts_with(owner + ' ') { r.steps.delete(key) }
	}
	for key, step in fresh { r.steps[key] = step }
	r.revisions[owner] = next
	return next
}

// A store reload discards old reservations and local timers. Running
// records replay from the beginning without counting a process crash.
pub fn (j RemovedJobs) reload_store(ctx context.Context) ! {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut v := d.load(false)!
	mut r := d.removals
	for key in r.active.keys() {
		mut batch := v.removal_row(key)!
		batch.running = ''
		batch.crashes = 0
		v.put_removal(batch)
	}
	d.publish(v, ctx)!
	r.active.clear()
	r.delays.clear()
}

pub fn (j RemovedJobs) runs(ctx context.Context) !int {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	view := d.load(false)!
	return view.docs.keys().filter(it.starts_with(removal_prefix)).len
}

pub fn (j RemovedJobs) advance(milliseconds int) ! {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	mut r := d.removals
	next := contracts.thing_retry_time(r.now, milliseconds)
	if next < 0 || d.registry.closed || !d.host.live() { return error(unavailable) }
	r.now = next
}

pub fn (j RemovedJobs) reports() ![]ThingJobReport {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() { return error(unavailable) }
	mut r := d.removals
	reports := r.reports.clone()
	r.reports.clear()
	return reports
}
