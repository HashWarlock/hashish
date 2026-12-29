module testing

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import json2
import rand
import sync

pub struct Tool {
pub:
	name        string
	version     int = 1
	replay_safe bool
	sequential  bool
	accept      fn (json2.Any) bool               @[required]
	execute     fn (string, json2.Any) !json2.Any @[required]
}

// A reload may replace only the compiled action. Durable keeps the
// original contract, replay policy, argument validator and tool order.
pub struct Update {
pub:
	plugin      string
	tool        string
	version     int
	replay_safe bool
	execute     fn (string, json2.Any) !json2.Any @[required]
}

@[heap]
struct Binding {
	owner   string
	version int
mut:
	run fn (string, json2.Any) !json2.Any @[required]
}

pub struct HarnessOptions {
pub:
	plugins  []string
	sections map[string]string
	follow_agent bool
	location ?SessionLocation
	start SessionChoice
	bearer string
	grants map[string]ToolGrant
}

// Resolve a whole repository or an individual plugin. Preserve the
// server's installation order even when selectors overlap.
pub fn worker_scripts(host Host, selectors []string) ![]string {
	s := host.instance
	if s.plan.tier != 3 || !s.live() || selectors.len > 64 { return error(unavailable) }
	mut missing := map[string]bool{}
	for name in selectors {
		if !repository_name(name) { return error(unavailable) }
		missing[name] = true
	}
	mut names := []string{}
	for plugin in s.plan.plugins {
		if plugin.name !in selectors && plugin.repository !in selectors { continue }
		missing.delete(plugin.name)
		missing.delete(plugin.repository)
		names << plugin.name
	}
	if missing.len > 0 || !s.live() { return error(unavailable) }
	return names
}

fn tools_for(host Host, enabled []string) !([]durable.TurnTool, map[string]&Binding) {
	s := host.instance
	if !contracts.fixture_worker(s.live(), s.plan.plugins.any(it.provider), false, true, 0) {
		return error(unavailable)
	}
	mut result := []durable.TurnTool{}
	mut names := map[string]&Binding{}
	for plugin in s.plan.plugins {
		if plugin.name !in enabled { continue }
		for tool in plugin.tools {
			if !contracts.fixture_worker(s.live(), true, tool.name in names, tool.replay_safe,
				result.len + 1) {
				return error(unavailable)
			}
			binding := &Binding{plugin.name, tool.version, tool.execute}
			names[tool.name] = binding
			result << durable.TurnTool{
				name:        tool.name
				version:     tool.version
				replay_safe: tool.replay_safe
				sequential:  tool.sequential
				accept:      tool.accept
				execute:     fn [binding] (id string, args json2.Any) !json2.Any {
					return binding.run(id, args)!
				}
			}
		}
	}
	return result, names
}

@[heap]
struct Restart {
mut:
	done   &sync.WaitGroup = sync.new_waitgroup()
	failed bool
}

@[heap]
struct Worker {
	tree     Tree
	server   &Instance
	session  string
	enabled  []string
	sections map[string]string
	tools    []durable.TurnTool
	bindings map[string]&Binding
	grants map[string]ToolGrant
	serial   &sync.Mutex = sync.new_mutex()
	gate     &sync.Mutex = sync.new_mutex()
mut:
	catalog        &SessionCatalog
	agent          AgentFollow
	scripts        Scripts
	objects        []Object
	failures       map[string]int
	cleanup_failed bool
	model          &Script
	turn           ?durable.TurnSession
	flight         ?&Restart
	closing        bool
	removed        bool
	generation     int = 1
	events         []string
}

@[noinit]
pub struct Harness {
	worker &Worker
pub:
	session   string
	workspace string
	dirs      Directories
}

fn (w &Worker) open(mode string) !durable.TurnSession {
	server := w.server
	mut script := w.model
	mut catalog := w.catalog
	names := w.tools.map(it.name)
	mut tools := []durable.TurnTool{}
	for tool in w.tools {
		if !w.agent.enabled {
			tools << tool
			continue
		}
		name := tool.name
		grant := w.grants[name] or { ToolGrant{} }
		tools << durable.TurnTool{
			...tool
			available: fn [w, name, grant] () bool { return w.offer(name, grant) }
		}
	}
	if !w.tree.intact() { return error(unavailable) }
	host := durable.TurnHost{
		model:     'faux-1'
		version:   1
		authorize: fn [server, names, mut catalog] (kind string, name string) bool {
			return ((kind == 'model' && name == 'faux-1') || (kind == 'tool' && name in names))
				&& catalog.allowed(server.live())
		}
		generate:  fn [mut script] (request json2.Any) !json2.Any {
			return script.answer(request)!
		}
	}
	return durable.open_turn_session(w.tree.dirs.data, 'session', mode, 'tester', host, tools)!
}

pub fn test_harness(server Host, options HarnessOptions) !Harness {
	mut s := server.instance
	s.enter()!
	defer { s.work.done() }
	if location := options.location {
		if !location.valid() { return error(unavailable) }
	}
	enabled := worker_scripts(server, options.plugins)!
	tools, bindings := tools_for(server, enabled)!
	for name, grant in options.grants {
		if !options.follow_agent || name !in bindings || !label(grant.thing) || !label(grant.tick) {
			return error(unavailable)
		}
	}
	prompt_text(options.sections, [])!
	id := rand.uuid_v4()
	prepared := server.prepare_session(options, id)!
	tree := make_tree()!
	mut w := &Worker{
		tree:     tree
		server:   s
		session:  id
		enabled:  enabled
		sections: options.sections.clone()
		tools:    tools
		bindings: bindings
		grants:   options.grants.clone()
		catalog:  &SessionCatalog{actor: Actor{'worker', id, ''}, sources: s.plan.providers}
		agent:    AgentFollow{ enabled: options.follow_agent, place: prepared.location }
		model:    &Script{}
	}
	h := Harness{w, id, id, tree.dirs}
	turn := w.open('create') or {
		tree.remove()!
		return error(unavailable)
	}
	w.turn = turn
	w.load_workers(turn, true) or {
		h.close()!
		return error(unavailable)
	}
	if !prepared.confirm() {
		h.close()!
		return error(unavailable)
	}
	w.events << 'start'
	server.on_close(fn [h] () ! { h.close()! }) or {
		h.close()!
		return error(unavailable)
	}
	return h
}

fn (w &Worker) current() !durable.TurnSession {
	w.gate.lock()
	defer { w.gate.unlock() }
	if w.closing || w.flight != none || !w.server.live() { return error(unavailable) }
	return w.turn or { return error(unavailable) }
}

pub fn (h Harness) respond(answers []string) ! {
	mut w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.current()!
	if answers.len > 128 || answers.any(it.len > 32768 || it.trim_space() == '') {
		return error(unavailable)
	}
	for text in answers {
		if text.starts_with(call_prefix) || text.starts_with(calls_prefix) { decode_calls(text)! }
	}
	w.model.queue = answers.clone()
	w.model.cursor = 0
}

pub fn (h Harness) latest() ![]json2.Any {
	w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.current()!
	return model.parse_json(model.encode(w.model.last))!.as_array()
}

pub fn (h Harness) results() ![]Result {
	return tool_results(h.latest()!)
}

pub fn (h Harness) offered_tools() ![]string {
	w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.current()!
	return w.model.tools.clone()
}

pub fn (h Harness) sections() !map[string]string {
	return prompt_sections(h.latest()!)
}

pub fn (h Harness) submit(id string, text string) ! {
	mut w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	if !w.offer('', ToolGrant{}) { return error(unavailable) }
	w.catalog.begin(w.server.live())!
	defer { w.catalog.end() }
	w.current()!.submit(id, text, 'reject')!
}

pub fn (h Harness) view() !json2.Any {
	w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	return w.current()!.view()!
}

fn (mut w Worker) step() ! {
	if !w.offer('', ToolGrant{}) { return error(unavailable) }
	w.catalog.begin(w.server.live())!
	defer { w.catalog.end() }
	session := w.current()!
	session.step() or {
		w.model.advance(false)!
		return error(unavailable)
	}
	w.model.advance(true)!
}

pub fn (h Harness) step() ! {
	mut w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.step()!
}

pub fn (h Harness) settle(id string) !string {
	mut w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	for steps in 0 .. 257 {
		session := w.current()!
		state := session.view()!.as_map()
		mut status := ''
		for submission in field(state, 'submissions').as_array() {
			if str_field(submission.as_map(), 'requestId') == id {
				status = str_field(submission.as_map(), 'status')
				break
			}
		}
		match contracts.fixture_drive(true, w.server.live(), status == 'done',
			status in ['queued', 'placed'] && str_field(state, 'phase') != 'idle', steps) {
			1 {
				answer := session.answer(id)!
				messages := field(answer.as_map(), 'model').as_array()
				if messages.len == 0 { return error(unavailable) }
				content := field(messages.last().as_map(), 'content').as_array()
				if content.len == 0 { return error(unavailable) }
				w.current()!
				return str_field(content[0].as_map(), 'text')
			}
			2 { w.step()! }
			else { return error(unavailable) }
		}
	}
	return error(unavailable)
}

pub fn (h Harness) ask(text string) !string {
	id := rand.uuid_v4()
	h.submit(id, text)!
	return h.settle(id)!
}

// Apply a whole batch between turns. A pending receipt always finishes
// with the implementation that originally accepted it.
pub fn (h Harness) reload(updates []Update) ! {
	mut w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	if updates.len !in 1 .. 33 { return error(unavailable) }
	session := w.current()!
	if str_field(session.view()!.as_map(), 'phase') != 'idle' { return error(unavailable) }
	mut replacements := []&Binding{}
	mut seen := map[string]bool{}
	for update in updates {
		binding := w.bindings[update.tool] or { return error(unavailable) }
		// Managed workers can only be replaced as complete objects.
		if w.scripts.sources.any(it.name == binding.owner) { return error(unavailable) }
		if !contracts.fixture_worker(w.server.live(), binding.owner == update.plugin,
			update.tool in seen, update.replay_safe && binding.version == update.version, updates.len) {
			return error(unavailable)
		}
		seen[update.tool] = true
		replacements << binding
	}
	w.gate.lock()
	defer { w.gate.unlock() }
	if w.closing || w.flight != none || !w.server.live() { return error(unavailable) }
	for i, mut binding in replacements { binding.run = updates[i].execute }
	w.events << 'reload'
}

pub fn (h Harness) transitions() []string {
	w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	return w.events.clone()
}

pub fn (h Harness) generation() int {
	w := h.worker
	w.gate.lock()
	defer { w.gate.unlock() }
	return w.generation
}

// Interrupt the old worker before waiting for a callback. The durable
// transaction decides whether the step committed. Concurrent restarts
// share a flight. Close waits for the same barrier and wins admission.
pub fn (h Harness) restart() ! {
	mut w := h.worker
	w.gate.lock()
	if w.closing {
		w.gate.unlock()
		return error(unavailable)
	}
	if flight := w.flight {
		w.gate.unlock()
		mut host := w.server
		host.count('worker.join')
		mut barrier := flight.done
		barrier.wait()
		if flight.failed { return error(unavailable) }
		return
	}
	mut flight := &Restart{}
	flight.done.add(1)
	w.flight = flight
	w.agent.signal()
	if turn := w.turn { turn.request_close() }
	w.gate.unlock()
	mut host := w.server
	host.count('worker.restart')
	w.serial.lock()
	defer {
		w.gate.lock()
		w.flight = none
		flight.done.done()
		w.gate.unlock()
		w.serial.unlock()
	}
	if old := w.turn {
		old.close()
		w.events << 'stop'
	}
	w.gate.lock()
	w.turn = none
	w.gate.unlock()
	w.retire_workers() or {
		flight.failed = true
		return error(failed_stop)
	}
	next := w.open('write') or {
		flight.failed = true
		return error(unavailable)
	}
	w.load_workers(next, true) or {
		next.close()
		flight.failed = true
		return error(unavailable)
	}
	w.gate.lock()
	w.turn = next
	if staged := w.agent.staged {
		w.agent.current = staged
		w.agent.staged = none
	}
	w.events << 'start'
	w.generation++
	w.gate.unlock()
}

pub fn (h Harness) close() ! {
	mut w := h.worker
	w.gate.lock()
	w.closing = true
	w.agent.signal()
	if turn := w.turn { turn.request_close() }
	active := w.flight
	w.gate.unlock()
	if ongoing := active {
		mut barrier := ongoing.done
		barrier.wait()
	}
	w.serial.lock()
	defer { w.serial.unlock() }
	if w.removed { return }
	if turn := w.turn {
		turn.close()
		w.events << 'stop'
	}
	w.retire_workers() or { w.cleanup_failed = true }
	w.model.queue.clear()
	w.model.last.clear()
	w.tree.remove()!
	w.removed = true
	if w.cleanup_failed { return error(failed_stop) }
}
