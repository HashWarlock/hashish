module testing

// Privileged test setup for ordinary Things and synthetic binding IDs.
// The store contains association metadata only. Never put secrets here.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, sha, str_field }
import json2
import rand

pub enum RecordPhase {
	absent
	workspace
	archived
	making
	live
}

pub struct ThingRecord {
pub:
	owner string
	thing string
	token string
}

struct BindingRow {
	key       ThingRecord
	committed bool
}

struct RecordSnapshot {
	revision int
mut:
	targets  map[string]bool
	bindings map[string]BindingRow
}

@[noinit]
pub struct ThingRecordStore {
	state &ThingQueue
}

const record_scope = 'pi.things.fixture'
const record_object = 'thing-records'

pub fn (j ThingJobs) records() !ThingRecordStore {
	q := j.state
	if !q.host.allows_hooks('pi.things') { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	if !q.live() { return error(unavailable) }
	return ThingRecordStore{q}
}

fn (r ThingRecord) valid() bool {
	return label(r.owner) && thing_text(r.thing) && thing_text(r.token)
}

// Read the phase and all associations at a single Chord revision. Reject
// malformed identities rather than treating a damaged binding as absent.
fn (q &ThingQueue) read_records() !RecordSnapshot {
	if !q.live() { return error(unavailable) }
	view := chord.read(q.host.tree.dirs.state, record_scope, record_object) or { return error(unavailable) }
	mut snapshot := RecordSnapshot{ revision: view.revision }
	for name, value in view.docs {
		if value !is map[string]json2.Any { return error(unavailable) }
		doc := value.as_map()
		thing := str_field(doc, 'thing')
		if !thing_text(thing) { return error(unavailable) }
		if name.starts_with('target/') {
			flag := field(doc, 'archived')
			if doc.len != 2 || name != 'target/' + sha(thing) || flag !is bool {
				return error(unavailable)
			}
			snapshot.targets[thing] = flag.bool()
		} else {
			key := ThingRecord{str_field(doc, 'owner'), thing, str_field(doc, 'token')}
			committed := field(doc, 'committed')
			if doc.len != 4 || name != 'record/' + sha(key.token) || !key.valid()
				|| committed !is bool {
				return error(unavailable)
			}
			snapshot.bindings[key.token] = BindingRow{key, committed.bool()}
		}
	}
	return snapshot
}

// Call only under the queue gate. No user hook runs in the transaction.
fn (q &ThingQueue) save_record(view RecordSnapshot, name string, fields map[string]json2.Any) ! {
	mut put := map[string]json2.Any{}
	mut remove := []string{}
	if fields.len == 0 {
		remove << name
	} else {
		put[name] = json2.Any(fields)
	}
	request := rand.uuid_v4()
	hash := digest(json2.Any([json2.Any(name), json2.Any(fields), json2.Any(view.revision)]))
	chord.commit_checked(q.host.tree.dirs.state, record_scope, record_object, view.revision,
		request, hash, put, remove, fn [q] () ! {
			if !q.live() { return error(unavailable) }
		}) or { return error(unavailable) }
}

// Only live and archived ordinary rows persist. A make is private to its
// store incarnation and loses eligibility on undo, reload or process loss.
pub fn (s ThingRecordStore) set_phase(thing string, phase RecordPhase) ! {
	mut q := s.state
	if !thing_text(thing) || !q.host.allows_hooks('pi.things') { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	view := q.read_records()!
	name := 'target/' + sha(thing)
	if phase in [.live, .archived] {
		q.save_record(view, name, {
			'thing':    json2.Any(thing)
			'archived': phase == .archived
		})!
	} else if thing in view.targets {
		q.save_record(view, name, map[string]json2.Any{})!
	}
	q.making.delete(thing)
	if phase == .making { q.making[thing] = rand.uuid_v4() }
}

fn (view RecordSnapshot) eligible(q &ThingQueue, thing string) bool {
	return contracts.thing_record_eligible(thing in view.targets, view.targets[thing], thing in q.making)
}

pub fn (s ThingRecordStore) check_thing(thing string) ! {
	q := s.state
	if !thing_text(thing) || !q.host.allows_hooks('pi.things') { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	view := q.read_records()!
	if !view.eligible(q, thing) { return error(unavailable) }
}

fn (view RecordSnapshot) owners(thing string) []string {
	mut names := []string{}
	for _, row in view.bindings {
		if row.key.thing == thing && row.key.owner !in names { names << row.key.owner }
	}
	names.sort()
	return names
}

pub fn (s ThingRecordStore) owners(thing string) ![]string {
	q := s.state
	if !thing_text(thing) || !q.host.allows_hooks('pi.things') { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	return q.read_records()!.owners(thing)
}

pub fn (s ThingRecordStore) is_bound(key ThingRecord) !bool {
	q := s.state
	if !key.valid() || !q.host.allows_hooks(key.owner) { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	view := q.read_records()!
	row := view.bindings[key.token]
	return contracts.thing_record_visible(key.token in view.bindings, row.key == key, row.committed, false)
}

fn (s ThingRecordStore) listing(owner string, thing string, pending bool) ![]ThingRecord {
	q := s.state
	if !q.host.allows_hooks(owner) || (!pending && !thing_text(thing)) { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	view := q.read_records()!
	mut list := []ThingRecord{}
	for _, row in view.bindings {
		exact := row.key.owner == owner && (pending || row.key.thing == thing)
		if contracts.thing_record_visible(true, exact, row.committed, pending) { list << row.key }
	}
	list.sort_with_compare(fn (a &ThingRecord, b &ThingRecord) int {
		if a.thing < b.thing || (a.thing == b.thing && a.token < b.token) { return -1 }
		if a.thing == b.thing && a.token == b.token { return 0 }
		return 1
	})
	return list
}

// Return zero or one row, ordered by Thing ID and reservation ID.
pub fn (s ThingRecordStore) pending(owner string) ![]ThingRecord {
	list := s.listing(owner, '', true)!
	if list.len == 0 { return []ThingRecord{} }
	return [list[0]]
}

pub fn (s ThingRecordStore) of_thing(owner string, thing string) ![]ThingRecord {
	return s.listing(owner, thing, false)
}
