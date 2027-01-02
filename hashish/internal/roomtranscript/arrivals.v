module roomtranscript

// Pi transcript/arrivals.ts (MIT, docs/vroom/PI-LICENSE). Scope one
// instance to one authorized transcript. A host supplies the visible
// tools and resolved slots. Deliveries describe results, never commands.
import hashish.internal.contracts
import json2

// Args and details are JSON strings. Empty details means absent.
// A nested slot has parent set to the script's call ID.
pub struct ArrivalSlot {
pub:
	id      string
	parent  string
	name    string
	status  string
	args    string
	details string
	summary bool
	failed  bool
}

pub struct ListedCall {
pub:
	id     i64
	name   string
	status string
	args   string
}

// Supply ordered, committed entries. The host projects tool results
// from their first model message, including the script's listed calls.
pub struct ArrivalEntry {
pub:
	id      i64
	kind    string
	call    string
	name    string
	failed  bool
	details string
	calls   []ListedCall
}

pub struct ArrivedCall {
pub:
	session string
	name    string
	args    string
	details string
}

struct Progress {
	name    string
	args    string
	details string
}

@[heap]
struct Watched {
	name string
mut:
	details string
	told    map[string]bool
	running map[string]Progress
}

@[noinit]
pub struct Arrivals {
	session string
	wanted  map[string]bool
mut:
	watched map[string]&Watched
	started bool
	newest  i64
}

pub fn arrivals(session string, tools []string) !Arrivals {
	if session == '' { return error('Missing transcript session') }
	mut wanted := map[string]bool{}
	for tool in tools {
		if tool == '' { return error('Missing tool name') }
		wanted[tool] = true
	}
	return Arrivals{ session: session, wanted: wanted }
}

pub fn (a Arrivals) watching() int {
	return a.watched.len
}

fn details_or(current string, fallback string) string {
	return if current == '' || current == 'null' { fallback } else { current }
}

// A script result can contain a model's truncated argument text. A
// scalar, array or incomplete object must never become tool arguments.
fn object_args(text string) string {
	if text == '' { return '{}' }
	value := json2.decode[json2.Any](text, strict: true) or { return '{}' }
	return if value is map[string]json2.Any { text } else { '{}' }
}

fn (a Arrivals) arrived(name string, args string, details string) ArrivedCall {
	return ArrivedCall{ session: a.session, name: name, args: object_args(args), details: details }
}

// Commit result entries before publishing the frame which removes their
// slots. Validate the entire frame before changing any watched state.
pub fn (mut a Arrivals) live(slots []ArrivalSlot) ![]ArrivedCall {
	mut current := map[string]bool{}
	mut ids := map[string]bool{}
	for s in slots {
		if s.id == '' || s.name == '' || s.id in ids || s.parent == s.id {
			return error('Invalid transcript slot')
		}
		ids[s.id] = true
		if s.parent == '' {
			current[s.id] = true
			if w := a.watched[s.id] {
				if w.name != s.name { return error('Transcript tool changed') }
			}
		}
	}
	for id, _ in a.watched {
		if !contracts.arrival_watch(true, id in current, false) { a.watched.delete(id) }
	}
	for s in slots {
		if s.parent != '' { continue }
		if mut w := a.watched[s.id] {
			w.details = s.details
		} else if contracts.arrival_watch(false, true, s.status == 'done') {
			a.watched[s.id] = &Watched{ name: s.name, details: s.details }
		}
	}
	mut delivered := []ArrivedCall{}
	for s in slots {
		if s.parent == '' { continue }
		mut w := a.watched[s.parent] or { continue }
		action := contracts.arrival_nested(true, s.name in a.wanted, !a.started, s.id in w.told, s.summary, s.failed)
		if action == 0 { continue }
		if action == 1 {
			w.running[s.id] = Progress{s.name, s.args, s.details}
			continue
		}
		last := w.running[s.id] or { Progress{} }
		w.running.delete(s.id)
		w.told[s.id] = true
		if action == 3 && (last.name == '' || last.name == s.name) {
			delivered << a.arrived(s.name, s.args, details_or(s.details, last.details))
		}
	}
	a.started = true
	return delivered
}

// A caller passes the rows' current call ID -> argument JSON lookup.
// No committed argument index or transcript history is retained here.
pub fn (mut a Arrivals) items(entries []ArrivalEntry, refs map[string]string) ![]ArrivedCall {
	mut previous := i64(0)
	for entry in entries {
		if !contracts.arrival_fresh(previous, entry.id) {
			return error('Unordered transcript entries')
		}
		previous = entry.id
	}
	mut delivered := []ArrivedCall{}
	for entry in entries {
		if !contracts.arrival_fresh(a.newest, entry.id) { continue }
		a.newest = entry.id
		if entry.kind != 'pi.tool-result' { continue }
		mut w := a.watched[entry.call] or { continue }
		a.watched.delete(entry.call)
		if entry.name != w.name { continue }
		if w.name in a.wanted && !entry.failed {
			delivered << a.arrived(w.name, refs[entry.call], details_or(entry.details, w.details))
		}
		if w.name != 'codemode' { continue }
		for call in entry.calls {
			if call.id < 0 || call.id > 9007199254740991 { continue }
			key := '${entry.call}/c${call.id}'
			if !contracts.arrival_listed(true, true, call.name in a.wanted, key in w.told, call.status == 'ok') {
				continue
			}
			w.told[key] = true
			if last := w.running[key] {
				if last.name == call.name {
					delivered << a.arrived(call.name, last.args, last.details)
				}
			} else {
				delivered << a.arrived(call.name, call.args, '')
			}
		}
	}
	return delivered
}
