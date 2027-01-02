module testing

// Pi testing/page/sources.ts and stand-in.ts (MIT, docs/vroom/PI-LICENSE).
// One writer per test case. Share the signal with authenticated loopback
// readers, never the page's mutable rows or its observer collection.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomplugins
import json2
import sync

pub struct StandInChange {
pub:
	value json2.Any
	ops   []json2.Any
}

pub type StandInObserver = fn (StandInChange)

struct PageFollower {
	id   i64
	tell StandInObserver @[required]
}

@[heap]
struct PageFeed {
	gate  &sync.Mutex = sync.new_mutex()
	state chord.LiveState
	input chord.LiveSource
	order chord.RowOrder
mut:
	closed    bool
	next      i64
	followers []PageFollower
}

@[noinit]
pub struct StandInSource {
	feed &PageFeed
	name string
}

@[noinit]
pub struct PageSubscription {
	feed &PageFeed
	id   i64
pub:
	initial json2.Any
}

fn page_feed(name string, order chord.RowOrder, first json2.Any) !StandInSource {
	state := chord.new_live_state()
	input := state.writable(first) or {
		state.close() or {}
		return err
	}
	return StandInSource{&PageFeed{state: state, input: input, order: order}, name}
}

pub fn stand_in_value(initial json2.Any) !StandInSource {
	return page_feed('', chord.RowOrder{}, initial)!
}

pub fn stand_in_rows(name string, key []string, order []string, rows []json2.Any) !StandInSource {
	roomplugins.plugin_member('hashish.testing', name)!
	if !label('rows-' + name) { return error(unavailable) }
	spec := chord.RowOrder{key: key.clone(), order: order.clone()}
	return page_feed('rows-' + name, spec, json2.Any(spec.sorted(rows)!))!
}

pub fn (s StandInSource) value() !json2.Any {
	s.feed.gate.lock()
	defer { s.feed.gate.unlock() }
	return s.feed.input.signal().read()!
}

pub fn (s StandInSource) watch(tell StandInObserver) !PageSubscription {
	mut f := s.feed
	f.gate.lock()
	defer { f.gate.unlock() }
	if f.followers.len >= 1024 { return error(unavailable) }
	first := f.input.signal().read()!
	f.next++
	f.followers << PageFollower{f.next, tell}
	return PageSubscription{f, f.next, first}
}

pub fn (w PageSubscription) detach() {
	mut f := w.feed
	f.gate.lock()
	defer { f.gate.unlock() }
	for i, observer in f.followers {
		if observer.id == w.id {
			f.followers.delete(i)
			break
		}
	}
}

fn (mut f PageFeed) update(next json2.Any) !([]PageFollower, StandInChange) {
	f.gate.lock()
	defer { f.gate.unlock() }
	prior := f.input.signal().read()!
	mut change := StandInChange{value: next}
	if f.order.key.len > 0 {
		if next !is []json2.Any { return error(unavailable) }
		delta := f.order.sorted_splices(prior.as_array(), f.order.sorted(next.as_array())!)!
		change = StandInChange{json2.Any(delta.rows), delta.ops}
	} else if !chord.same_json_value(prior, next)! {
		change = StandInChange{next, [json2.Any([json2.Any('r'), next])]}
	}
	if change.ops.len == 0 { return []PageFollower{}, change }
	f.input.set(change.value)!
	return f.followers.clone(), change
}

// Snapshot listeners before dispatch. Detaching during a callback affects
// the next change. No user callbacks run with the observation lock held.
pub fn (s StandInSource) set(next json2.Any) ! {
	mut feed := s.feed
	listeners, change := feed.update(next)!
	for listener in listeners { listener.tell(change) }
}

fn (s StandInSource) open() bool {
	s.feed.gate.lock()
	defer { s.feed.gate.unlock() }
	return !s.feed.closed
}

// Serve a whole ordered member. The host grants a new positive epoch
// after each role change. A prior hold cannot inherit a later grant.
pub fn (s StandInSource) object(grant fn (Actor) i64) !TestObject {
	if s.name == '' || !s.open() { return error(unavailable) }
	return TestObject{
		name:        s.name
		version:     1
		fingerprint: s.fingerprint()
		admit:       fn [s, grant] (actor Actor, params json2.Any) !ObjectBinding {
			if params !is map[string]json2.Any || params.as_map().len != 0 {
				return error(unavailable)
			}
			person := actor.kind == 'person' && actor.sign_in != ''
			epoch := grant(actor)
			if !contracts.page_source_granted(person, s.open(), epoch, epoch) {
				return error(unavailable)
			}
			return ObjectBinding{
				observe_gate: s.feed.gate
				ordered:      {0: s.feed.order}
				followed:     {0: s.feed.input.signal()}
				live:         fn [s, grant, actor, epoch, person] () bool {
					return contracts.page_source_granted(person, s.open(), epoch, grant(actor))
				}
				invoke:       fn (_ int, _ json2.Any) !json2.Any { return error(unavailable) }
				close:        fn () ! {}
			}
		}
	}
}

// This is a view over a member the reader may already read in full.
// Pagination never serves as an access boundary. Every read and request
// for more rows must pass the original session's authorization again.
@[noinit]
pub struct StandInList {
	held  ClientObject
	order chord.RowOrder
	first int
mut:
	end ?chord.RowPosition
}

pub struct StandInPage {
pub:
	rows       []json2.Any
	more_after bool
}

// Zero selects the whole list. Always establish its first position at
// open, even when the first read by the caller comes after a change.
pub fn (s StandInSource) list(client LocalClient, first int) !StandInList {
	if s.name == '' || first < 0 || first > 65536 { return error(unavailable) }
	member := client.hold_following(s.name, 1, s.fingerprint(), json2.Any(map[string]json2.Any{}),
		[0])!
	mut view := StandInList{held: member, order: s.feed.order, first: first}
	view.read(true, true) or {
		member.release() or {}
		return err
	}
	return view
}

fn (s StandInSource) fingerprint() string {
	shape := json2.encode([s.feed.order.key, s.feed.order.order])
	return model.sha(s.name + '/1/' + shape)[7..23]
}

fn (mut view StandInList) read(opening bool, advance bool) !StandInPage {
	state := view.held.updates()!
	raw := state.values[0] or { return error(unavailable) }
	if 0 in state.failed || raw !is []json2.Any { return error(unavailable) }
	rows := raw.as_array()
	if rows.len > 65536 { return error(unavailable) }
	mut count := if opening { 0 } else { rows.len }
	if end := view.end { count = end.through(rows)! }
	if advance {
		count = contracts.page_source_count(count, rows.len, view.first)
		if count < rows.len {
			view.end = view.order.position(rows[count - 1])!
		} else {
			view.end = none
		}
	}
	return StandInPage{rows[..count].clone(), count < rows.len}
}

pub fn (mut view StandInList) current() !StandInPage {
	return view.read(false, false)!
}

pub fn (mut view StandInList) more() !StandInPage {
	return view.read(false, true)!
}

pub fn (view StandInList) close() ! {
	view.held.release()!
}

pub fn (s StandInSource) close() ! {
	mut f := s.feed
	f.gate.lock()
	defer { f.gate.unlock() }
	f.state.close()!
	f.closed = true
	f.followers.clear()
}
