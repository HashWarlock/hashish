module testing

import hashish.internal.contracts
import hashish.internal.model { sha }
import json2

// A prepared promotion cannot authorize another owner, token or make.
@[noinit]
pub struct RecordPromotion {
	records  ThingRecordStore
	key      ThingRecord
	epoch    int
	revision int
	make     string
	ready    bool
}

fn (view RecordSnapshot) action(q &ThingQueue, command int, key ThingRecord) int {
	row := view.bindings[key.token]
	return contracts.thing_record_action(command, view.eligible(q, key.thing), key.token in view.bindings,
		row.key == key, row.committed)
}

pub fn (s ThingRecordStore) stage_commit(key ThingRecord) !RecordPromotion {
	q := s.state
	if !key.valid() || !q.host.allows_hooks(key.owner) { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	view := q.read_records()!
	return RecordPromotion{s, key, q.epoch, view.revision, q.making[key.thing], view.action(q, 2, key) == 3}
}

pub fn (p RecordPromotion) publish() !string {
	return p.records.apply(2, p.key, p)
}

fn (s ThingRecordStore) apply(command int, key ThingRecord, staged ?RecordPromotion) !string {
	q := s.state
	allowed := key.valid() && q.host.allows_hooks(key.owner)
	if !allowed { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	view := q.read_records()!
	action := view.action(q, command, key)
	if command == 2 {
		mut current := true
		mut same_make := true
		if p := staged {
			current = p.ready && p.epoch == q.epoch && p.revision == view.revision
			same_make = p.make == q.making[key.thing]
		}
		if !contracts.thing_record_publish(action, q.live(), current, same_make, allowed) {
			return 'changed'
		}
	}
	name := 'record/' + sha(key.token)
	match action {
		1, 3 {
			q.save_record(view, name, {
				'thing':     json2.Any(key.thing)
				'owner':     key.owner
				'token':     key.token
				'committed': action == 3
			})!
			return if action == 1 { 'reserved' } else { 'committed' }
		}
		2 { return 'collision' }
		4 { q.save_record(view, name, map[string]json2.Any{})! }
		5 {}
		else { return 'changed' }
	}
	return 'null'
}

pub fn (s ThingRecordStore) reserve(key ThingRecord) !string {
	return s.apply(1, key, none)
}

pub fn (s ThingRecordStore) commit(key ThingRecord) !string {
	return s.apply(2, key, none)
}

pub fn (s ThingRecordStore) cancel_pending(key ThingRecord) ! {
	s.apply(3, key, none)!
}

pub fn (s ThingRecordStore) remove(key ThingRecord) ! {
	s.apply(4, key, none)!
}
