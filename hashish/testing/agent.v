module testing

import hashish.internal.contracts
import time

// Synthetic identifiers only. Locations are labels, never opened as paths.
// A missing tool list inherits the agent's whole set. An empty one gives none.
pub struct ConversationChoice {
pub:
	conversation string
	model        string
	location     string
	tools        ?[]string
	archived     bool
}

pub struct HeldThing {
pub:
	slot      string
	kind      string
	thing     string
	id        string
	workspace string
	depth     int
	granted   []string
}

pub struct AgentFrame {
pub:
	main     string
	model    string
	location string
	choices  []ConversationChoice
	archived []string
	holds    []HeldThing
}

pub struct AgentSettings {
pub:
	known         bool
	ended         bool
	main          string
	model         string
	location      string
	conversations map[string]ConversationChoice
}

pub struct ToolGrant {
pub:
	thing string
	tick  string
}

struct AgentSnapshot {
	settings AgentSettings
	holds    []HeldThing
	thinking string = 'off'
}

struct AgentSignal {
	changed chan bool
}

// Protected by Worker.gate. Readers get copies, never references to
// server state. A single pending notification covers consecutive edits.
struct AgentFollow {
	enabled bool
mut:
	version int
	place   ?SessionLocation
	current AgentSnapshot
	staged  ?AgentSnapshot
	next_id int
	watch   map[int]AgentSignal
}

fn (c ConversationChoice) detached() ConversationChoice {
	if tools := c.tools {
		return ConversationChoice{ ...c, tools: tools.clone() }
	}
	return c
}

fn (a AgentSettings) copy() AgentSettings {
	mut rows := map[string]ConversationChoice{}
	for key, row in a.conversations { rows[key] = row.detached() }
	return AgentSettings{ ...a, conversations: rows }
}

fn (a AgentFrame) snapshot() !AgentSnapshot {
	if !label(a.main) || !label(a.model) || (a.location != '' && !label(a.location))
		|| a.choices.len > 256 || a.archived.len > 256 || a.holds.len > 256 {
		return error(unavailable)
	}
	mut rows := map[string]ConversationChoice{}
	for entry in a.choices {
		if !label(entry.conversation) || (entry.model != '' && !label(entry.model))
			|| (entry.location != '' && !label(entry.location)) || entry.archived {
			return error(unavailable)
		}
		if names := entry.tools {
			if names.len > 32 || !names.all(label(it)) { return error(unavailable) }
		}
		rows[entry.conversation] = entry.detached()
	}
	for key in a.archived {
		if !label(key) { return error(unavailable) }
		prior := rows[key] or { ConversationChoice{ conversation: key } }
		rows[key] = ConversationChoice{ ...prior, archived: true }
	}
	mut holds := []HeldThing{}
	mut seen := map[string]bool{}
	for entry in a.holds {
		if !label(entry.slot) || !label(entry.kind) || !label(entry.thing) || !label(entry.id)
			|| !label(entry.workspace) || entry.depth < 0 || entry.depth > 256
			|| entry.granted.len > 64 || !entry.granted.all(label(it)) {
			return error(unavailable)
		}
		key := entry.slot + '/' + entry.thing
		if seen[key] { return error(unavailable) }
		seen[key] = true
		holds << HeldThing{ ...entry, granted: entry.granted.clone() }
	}
	return AgentSnapshot{ settings: AgentSettings{true, false, a.main, a.model, a.location, rows}, holds: holds }
}

fn (a AgentSnapshot) find(thing string) ?HeldThing {
	index := held_index(a.holds, thing)?
	entry := a.holds[index]
	return HeldThing{ ...entry, granted: entry.granted.clone() }
}

fn (mut a AgentFollow) signal() {
	for _, listener in a.watch {
		if listener.changed.len == 0 { listener.changed <- true }
	}
}

fn (a AgentFollow) allows(tool string, grant ToolGrant) bool {
	if !a.enabled { return grant.thing == '' }
	s := a.current.settings
	row := s.conversations[s.main] or { ConversationChoice{} }
	provider := if row.model == '' { s.model } else { row.model }
	mut allowed_name := true
	if names := row.tools { allowed_name = tool == '' || tool in names }
	entry := a.current.find(grant.thing) or { HeldThing{} }
	return contracts.fixture_agent_offer(s.known, s.ended, row.archived, provider == 'faux-1',
		allowed_name, grant.thing != '', entry.thing != '', grant.tick in entry.granted)
}

fn (w &Worker) offer(tool string, grant ToolGrant) bool {
	w.gate.lock()
	defer { w.gate.unlock() }
	return !w.closing && w.flight == none && w.server.live() && w.agent.allows(tool, grant)
}

// The owning server alone can replace a snapshot. A denial freezes the
// current worker even if a restoration arrives before it sees the end.
// The replacement worker picks up the latest restored snapshot on restart.
pub fn (s Host) publish_agent(h Harness, expected int, frame AgentFrame) !int {
	return s.change_agent(h, expected, frame.snapshot()!)!
}

pub fn (s Host) end_agent(h Harness, expected int) !int {
	return s.change_agent(h, expected, none)!
}

fn (s Host) change_agent(h Harness, expected int, next ?AgentSnapshot) !int {
	mut w := h.worker
	w.gate.lock()
	defer { w.gate.unlock() }
	mode := contracts.fixture_agent_publish(s.instance.live(), s.instance.identity == w.server.identity, w.agent.enabled,
		w.agent.current.settings.ended, w.closing || w.flight != none, w.agent.version, expected)
	if mode == 0 { return error(unavailable) }
	if snapshot := next {
		if mode == 2 {
			w.agent.staged = snapshot
		} else {
			w.agent.current = snapshot
		}
	} else {
		w.agent.current = AgentSnapshot{ ...w.agent.current, settings: AgentSettings{ ...w.agent.current.settings, ended: true }, holds: []HeldThing{} }
		w.agent.staged = none
		if turn := w.turn { turn.request_close() }
	}
	w.agent.version++
	w.agent.signal()
	return w.agent.version
}

pub fn (h Harness) agent_settings() !AgentSettings {
	w := h.worker
	w.gate.lock()
	defer { w.gate.unlock() }
	if w.closing || w.flight != none || !w.server.live() || !w.agent.enabled {
		return error(unavailable)
	}
	return w.agent.current.settings.copy()
}

fn (w &Worker) following() bool {
	return w.agent.enabled && !w.agent.current.settings.ended && w.server.live()
		&& w.flight == none && !w.closing
}

fn (mut w Worker) unwatch(id int) {
	w.gate.lock()
	defer { w.gate.unlock() }
	w.agent.watch.delete(id)
}

// A case wait supplies cancellation and diagnostics. The predicate runs
// only for an observed version, outside the worker lock. Both generation
// and version are rechecked afterwards, including for reentrant predicates.
pub fn (h Harness) held(thing string, matches fn (HeldThing) bool, wait CaseWait) !HeldThing {
	defer { wait.settle() }
	mut w := h.worker
	w.gate.lock()
	if !label(thing) || !w.following() || w.agent.watch.len >= 128 || w.agent.next_id >= 2147483647 {
		w.gate.unlock()
		return error(unavailable)
	}
	w.agent.next_id++
	id := w.agent.next_id
	generation := w.generation
	changed := chan bool{cap: 1}
	w.agent.watch[id] = AgentSignal{changed}
	w.gate.unlock()
	defer { w.unwatch(id) }
	mut previous := -1
	for !wait.aborted() {
		w.gate.lock()
		if !w.following() || w.generation != generation {
			w.gate.unlock()
			break
		}
		version := w.agent.version
		entry := if previous != version {
			w.agent.current.find(thing) or { HeldThing{} }
		} else {
			HeldThing{}
		}
		w.gate.unlock()
		if previous != version {
			previous = version
			found := entry.thing != ''
			accepted := found && matches(entry)
			w.gate.lock()
			action := contracts.fixture_held_answer(w.following(), w.generation == generation,
				wait.aborted(), version == w.agent.version, found, accepted)
			w.gate.unlock()
			if action == 0 { break }
			if action == 2 { return entry }
		}
		select {
			_ := <-changed {
			}
			10 * time.millisecond {
			}
		}
	}
	return error(unavailable)
}
