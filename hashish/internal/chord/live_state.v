module chord

// A host's in-process state graph. Only detached JSON crosses callbacks.
// A short entry lock excludes concurrent and reentrant dispatch without
// holding an OS lock over a compute, adapter or observer.
import hashish.internal.contracts
import hashish.internal.model { encode, parse_json }
import json2
import sync

const live_closed = 'Vroom state is closed'
const live_busy = 'Vroom state is dispatching'
const live_invalid = 'Invalid Vroom state operation'
const live_limit = 4096

enum LiveKind {
	source
	derive
	registry
	mapping
}

type LiveCompute = fn ([]json2.Any) !json2.Any

type LiveListener = fn (string, json2.Any) !

// Observations retain only their ticket list, never an entire retired node.
struct LiveListeners {
mut:
	callbacks map[i64]LiveListener
}

@[heap]
struct LiveNode {
	id      i64
	kind    LiveKind
	version i64
	inputs  []i64
	compute ?LiveCompute
	record  ?&RegistryRecord
mut:
	dependents      map[i64]bool
	listeners       &LiveListeners = &LiveListeners{}
	mapped_from     string
	mapping_failure string
	failure_origins map[i64]bool
	last_frame      string
	last_failed     bool
	dirty           bool = true
	evaluating      bool
	failed          bool
	reported        bool
	value           string
	// Provider and contribution lifetimes behind the last good value.
	origins map[i64]bool
}

struct LiveGraph {
mut:
	gate        &sync.Mutex = sync.new_mutex()
	running     bool
	closed      bool
	next        i64
	nodes       map[i64]&LiveNode
	registries  map[string]i64
	pending     map[i64]bool
	adopting    bool
	events      []string
	dropped     i64
	computes    i64
	composes    i64
	adapts      i64
	projections i64
}

@[noinit]
pub struct LiveState {
	graph &LiveGraph
}

@[noinit]
pub struct LiveSignal {
	graph &LiveGraph
	id    i64
}

@[noinit]
pub struct LiveSource {
	signal LiveSignal
}

@[noinit]
pub struct LiveWrite {
	signal LiveSignal
	value  json2.Any
}

@[noinit]
pub struct LiveObservation {
	graph     &LiveGraph
	listeners &LiveListeners
	ticket    i64
pub:
	initial json2.Any
}

pub struct LiveCounts {
pub:
	computes        i64
	composes        i64
	adapts          i64
	projections     i64
	dropped_reports i64
}

pub fn new_live_state() LiveState {
	return LiveState{&LiveGraph{}}
}

fn (mut g LiveGraph) enter() ! {
	g.gate.lock()
	defer { g.gate.unlock() }
	if g.closed { return error(live_closed) }
	if g.running { return error(live_busy) }
	g.running = true
}

fn (mut g LiveGraph) leave() {
	g.gate.lock()
	g.running = false
	g.gate.unlock()
}

fn (mut g LiveGraph) ticket() i64 {
	g.next++
	return g.next
}

fn (mut g LiveGraph) insert(node &LiveNode) ! {
	if g.nodes.len >= live_limit { return error(live_invalid) }
	g.nodes[node.id] = node
	for id in node.inputs {
		mut parent := g.nodes[id]!
		parent.dependents[node.id] = true
	}
}

fn live_json(value json2.Any) !string {
	json_budget(value, 0, 1048576)!
	text := encode(value)
	if text.len > 1048576 { return error(live_invalid) }
	return text
}

pub fn (s LiveState) writable(initial json2.Any) !LiveSource {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	id := g.ticket()
	g.insert(&LiveNode{ id: id, kind: .source, value: live_json(initial)!, dirty: false })!
	return LiveSource{LiveSignal{s.graph, id}}
}

pub fn (s LiveSource) signal() LiveSignal {
	return s.signal
}

pub fn (s LiveSource) write(value json2.Any) LiveWrite {
	return LiveWrite{s.signal, value}
}

pub fn (s LiveSource) set(value json2.Any) ! {
	LiveState{s.signal.graph}.commit([s.write(value)])!
}

// Decide admission under the entry lock. A busy dispatcher owns the node
// table, so another writer must never look up a node during that time.
fn (mut g LiveGraph) enter_writes(writes []LiveWrite) ! {
	g.gate.lock()
	defer { g.gate.unlock() }
	if writes.len == 0 { return error(live_invalid) }
	for write in writes {
		same := write.signal.graph == g
		mut writable := false
		if !g.closed && !g.running && same {
			if n := g.nodes[write.signal.id] { writable = n.kind == .source }
		}
		if !contracts.live_accept(g.closed, g.running, same, writable, writes.len) {
			if g.closed { return error(live_closed) }
			if g.running { return error(live_busy) }
			return error(live_invalid)
		}
	}
	g.running = true
}

// Validate and freeze all values before installing any. A repeated
// source within a batch retains the last assignment.
pub fn (s LiveState) commit(writes []LiveWrite) ! {
	mut g := s.graph
	g.enter_writes(writes)!
	defer { g.leave() }
	mut staged := map[i64]string{}
	for write in writes {
		staged[write.signal.id] = live_json(write.value)!
	}
	g.adopting = true
	mut changed := []i64{}
	for id, text in staged {
		mut node := g.nodes[id]!
		if text == node.value { continue }
		node.value = text
		changed << id
	}
	g.invalidate(changed, 0)
	g.adopting = false
	g.flush()
}

pub fn (s LiveState) derive(inputs []LiveSignal, compute fn ([]json2.Any) !json2.Any) !LiveSignal {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	if inputs.len > 256 { return error(live_invalid) }
	for input in inputs {
		if input.graph != s.graph || input.id !in g.nodes { return error(live_invalid) }
	}
	id := g.ticket()
	g.insert(&LiveNode{ id: id, kind: .derive, inputs: inputs.map(it.id), compute: compute })!
	return LiveSignal{s.graph, id}
}

fn (mut g LiveGraph) report(event map[string]json2.Any) {
	if g.events.len >= 256 {
		g.dropped++
		return
	}
	g.events << encode(event)
}

pub fn (s LiveState) reports() ![]json2.Any {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	mut result := []json2.Any{cap: g.events.len}
	for text in g.events { result << parse_json(text)! }
	g.events.clear()
	return result
}

pub fn (s LiveState) counts() !LiveCounts {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	return LiveCounts{g.computes, g.composes, g.adapts, g.projections, g.dropped}
}

// A withdrawal invalidates even already dirty nodes. Their fallback
// might still be the earlier composition that referred to that owner.
fn (mut g LiveGraph) invalidate(roots []i64, retired i64) {
	mut queue := roots.clone()
	mut visited := map[i64]bool{}
	for pos := 0; pos < queue.len; pos++ {
		id := queue[pos]
		if id in visited { continue }
		visited[id] = true
		mut node := g.nodes[id] or { continue }
		if retired > 0 { node.retire(retired) }
		if node.kind != .source { node.dirty = true }
		g.pending[id] = true
		for child, _ in node.dependents { queue << child }
	}
}

// The last attempted table and the last successful result may depend
// on different owners. Evict each independently on withdrawal.
fn (mut node LiveNode) retire(retired i64) {
	mut changed := false
	if mut rec := node.record {
		changed = rec.lifetime == retired
		if node.kind == .registry {
			if retired in rec.attempt {
				rec.signature.clear()
				rec.attempt.clear()
			}
			for _, mut entry in rec.entries {
				if retired in entry.adapted_origins {
					entry.adapted_origins.clear()
					entry.adapted = ''
					entry.from = ''
				}
			}
		}
	}
	if retired in node.failure_origins {
		node.mapping_failure = ''
		node.failure_origins.clear()
	}
	if !contracts.registry_keep(node.value != '', changed, retired in node.origins) {
		node.value = ''
		node.origins.clear()
		node.last_frame = ''
		node.mapped_from = ''
	}
	if changed { node.reported = false }
}

fn (mut n LiveNode) inherit(other &LiveNode) {
	for origin, _ in other.origins { n.origins[origin] = true }
}

fn (mut g LiveGraph) compute_value(mut node LiveNode, depth int) !string {
	mut inputs := []json2.Any{cap: node.inputs.len}
	for id in node.inputs {
		parent := g.resolve(id, depth + 1)!
		if parent.failed { return error('Unavailable Vroom input') }
		inputs << parse_json(parent.value)!
	}
	compute := node.compute or { return error(live_invalid) }
	g.computes++
	output := compute(inputs) or {
		if contracts.registry_episode(node.reported, true) {
			g.report({
				'kind': json2.Any('derive_failed')
			})
		}
		node.reported = true
		return error('Vroom derive failed')
	}
	text := live_json(output)!
	node.origins.clear()
	for id in node.inputs { node.inherit(g.nodes[id]!) }
	node.reported = false
	return text
}

fn (mut g LiveGraph) resolve(id i64, depth int) !&LiveNode {
	mut node := g.nodes[id] or { return error(live_invalid) }
	if !node.dirty { return node }
	if node.evaluating || depth > 128 { return error('Invalid Vroom dependency cycle or depth') }
	node.evaluating = true
	defer {
		node.evaluating = false
		node.dirty = false
	}
	value := if node.kind == .derive {
		g.compute_value(mut node, depth) or {
			node.failed = true
			return node
		}
	} else {
		g.registry_value(mut node, depth) or {
			node.failed = true
			return node
		}
	}
	node.value = value
	node.failed = false
	return node
}

fn (n &LiveNode) current() !json2.Any {
	if n.value == '' || (n.failed && n.kind == .derive) { return error('Unavailable Vroom value') }
	return parse_json(n.value)!
}

pub fn (s LiveSignal) read() !json2.Any {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	node := g.resolve(s.id, 0)!
	return node.current()!
}

pub fn (s LiveSignal) failed() !bool {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	return g.resolve(s.id, 0)!.failed
}

// Snapshot registration IDs, then check each just before dispatch.
// A callback can detach itself or a later observer during delivery.
pub fn (s LiveSignal) observe(listener fn (string, json2.Any) !) !LiveObservation {
	watch, _ := s.start_observation(listener, false)!
	return watch
}

// A remote binding may start while a derived member is unavailable.
// Subscribe atomically even then, so its first recovery cannot be lost.
pub fn (s LiveSignal) observe_recovering(listener fn (string, json2.Any) !) !(LiveObservation, bool) {
	return s.start_observation(listener, true)!
}

fn (s LiveSignal) start_observation(listener fn (string, json2.Any) !, recover bool) !(LiveObservation, bool) {
	mut g := s.graph
	g.enter()!
	defer { g.leave() }
	mut n := g.resolve(s.id, 0)!
	initial := if recover && n.failed { json2.Any(json2.null) } else { n.current()! }
	ticket := g.ticket()
	g.gate.lock()
	defer { g.gate.unlock() }
	if n.listeners.callbacks.len >= 256 { return error(live_invalid) }
	n.listeners.callbacks[ticket] = listener
	n.last_frame = n.value
	n.last_failed = n.failed
	return LiveObservation{s.graph, n.listeners, ticket, initial}, n.failed
}

pub fn (watch LiveObservation) dispose() {
	mut g := watch.graph
	g.gate.lock()
	defer { g.gate.unlock() }
	mut listeners := watch.listeners
	listeners.callbacks.delete(watch.ticket)
}

fn (mut g LiveGraph) listeners(node &LiveNode) []i64 {
	g.gate.lock()
	defer { g.gate.unlock() }
	return node.listeners.callbacks.keys()
}

fn (mut g LiveGraph) deliver(mut n LiveNode, tickets []i64, end bool) {
	mode := contracts.live_delivery(tickets.len > 0, !g.adopting, n.failed, n.last_failed, n.value == n.last_frame)
	n.last_frame = n.value
	n.last_failed = n.failed
	if mode == 0 && !end { return }
	kind := if end {
		'ended'
	} else if mode == 1 {
		'value'
	} else {
		'failed'
	}
	for ticket in tickets {
		g.gate.lock()
		listener := n.listeners.callbacks[ticket] or {
			g.gate.unlock()
			continue
		}
		if end { n.listeners.callbacks.delete(ticket) }
		g.gate.unlock()
		payload := if kind == 'value' {
			parse_json(n.value) or { continue }
		} else {
			json2.Any(json2.null)
		}
		listener(kind, payload) or {
			g.report({
				'kind': json2.Any('listener_error')
			})
		}
	}
}

fn (mut g LiveGraph) flush() {
	for id, _ in g.pending {
		mut n := g.nodes[id] or { continue }
		tickets := g.listeners(n)
		if tickets.len == 0 { continue }
		g.resolve(id, 0) or { continue }
		g.deliver(mut n, tickets, false)
	}
	g.pending.clear()
}

pub fn (s LiveState) close() ! {
	mut g := s.graph
	g.gate.lock()
	if g.closed {
		g.gate.unlock()
		return
	}
	if g.running {
		g.gate.unlock()
		return error(live_busy)
	}
	g.closed = true
	g.gate.unlock()
	for _, mut node in g.nodes {
		tickets := g.listeners(node)
		g.deliver(mut node, tickets, true)
	}
	g.nodes.clear()
	g.registries.clear()
	g.events.clear()
}
