module roomplugins

// Pi subagents/agents.ts, agent-list.tsx and conversation-commands.tsx
// (MIT, docs/vroom/PI-LICENSE). A visit belongs to one authenticated
// view. The browser supplies presentation choices, never the scope.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativeicu
import hashish.internal.storage
import json2

pub struct SubagentScope {
pub:
	product   string
	principal string
	session   string
	agent     string
}

pub struct SubagentAccess {
pub:
	generation i64
	read       bool
	archive    bool
}

pub struct SubagentDisplay {
pub:
	query    string
	expanded bool
	list     bool
	menu     bool
}

pub struct SubagentFrame {
pub:
	summary string
	list    string
	command string
	choices string
	after_ms i64
}

pub struct SubagentTarget {
pub:
	session      string
	conversation string
	name         string
	archived     bool
}

struct AgentCounts {
mut:
	failed  int
	running int
	done    int
}

struct AgentLine {
	target SubagentTarget
	state  string
	group  int
	at     i64
	start  i64 = -1
	forked bool
	reason string
	model  string
	score  int
}

@[heap]
struct AgentVisit {
	base     &DeploymentState
	scope    SubagentScope
	issued   i64
	grant    fn (SubagentScope) SubagentAccess @[required]
	rank     fn (string, string) !int          @[required]
	label    fn (string, string) string        @[required]
mut:
	closed  bool
	shown   map[string]SubagentTarget
	actions bool
	done    []SubagentTarget
	counts  AgentCounts
	held    AgentCounts
	until   i64
	order   []SubagentTarget
	bulk    bool
	batch   i64
	cursor  int
	problem string
}

@[noinit]
pub struct SubagentList {
	visit &AgentVisit
}

pub fn (_ SubagentList) str() string { return '[private subagent list]' }
pub fn (_ SubagentFrame) str() string { return '[private subagent view]' }
pub fn (_ SubagentTarget) str() string { return '[private subagent tab]' }

// The trusted application supplies read-only, non-reentrant callbacks.
// The generation covers sign-in, membership and the session incarnation.
// The model lookup must only use display names approved for this viewer.
pub fn (h PluginDeployment) subagent_list(scope SubagentScope, grant fn (SubagentScope) SubagentAccess,
	rank fn (string, string) !int, label fn (string, string) string) !SubagentList {
	if !model.valid_principal(scope.principal) || !failure_label(scope.session)
		|| !profile_label(scope.agent) || h.state.scope != model.sha('deployment\x00' + scope.product) {
		return error(owner_forbidden)
	}
	access := grant(scope)
	if !access.read || access.generation <= 0 { return error(owner_forbidden) }
	visit := &AgentVisit{
		base: h.state
		scope: scope
		issued: access.generation
		grant: grant
		rank: rank
		label: label
	}
	h.state.gate.lock()
	defer { h.state.gate.unlock() }
	visit.book(false)!
	return SubagentList{visit}
}

fn (v &AgentVisit) access(write bool) !SubagentAccess {
	if v.closed || !v.base.granted() { return error(owner_forbidden) }
	a := v.grant(v.scope)
	if !contracts.sub_list_authority(!v.closed, v.issued, a.generation, a.read, write, a.archive) {
		return error(owner_forbidden)
	}
	return a
}

fn (v &AgentVisit) book(write bool) !SessionBook {
	v.access(write)!
	v.base.current()!
	mut db := storage.private_sqlite_reader(v.base.root, deployment_file)!
	defer { db.close() }
	db.exec('BEGIN;')!
	v.base.work_authority(db)!
	row, book := v.base.read_profile(db, v.scope.session)!
	if row.agent != v.scope.agent { return error(owner_forbidden) }
	return book
}

pub fn (p SubagentList) close() {
	mut v := p.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	v.closed = true
	v.shown.clear()
	v.done.clear()
	v.order.clear()
}

fn (b &SessionBook) list_target(session string, key string) !SubagentTarget {
	name := b.thread_name(key)
	if name == '' || key !in b.listed || key == model.str_field(b.profile, 'main') {
		return error(owner_invalid)
	}
	return SubagentTarget{session, key, name, key in b.archived}
}

// Stable conversation keys, never names. Archived names may be reused.
pub fn (p SubagentList) open(key string) !SubagentTarget {
	v := p.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	book := v.book(false)!
	shown := v.shown[key] or { return error(owner_invalid) }
	if book.list_target(v.scope.session, key)! != shown { return error(owner_invalid) }
	v.access(false)!
	return shown
}

fn subagent_group(row json2.Any) int {
	kind := source_kind(source_value(row, 'run'))
	return contracts.sub_list_group(kind == 'failed', kind == 'busy', kind == 'idle',
		source_value(row, 'lastActivityAt').i64() > 0)
}

fn compare_subagent_lines(a &AgentLine, b &AgentLine) int {
	if a.score != b.score { return if a.score > b.score { -1 } else { 1 } }
	if !a.target.archived && (a.state == 'busy') != (b.state == 'busy') {
		return if a.state == 'busy' { -1 } else { 1 }
	}
	if a.at != b.at { return if a.at > b.at { -1 } else { 1 } }
	return model.key_order(b.target.conversation, a.target.conversation)
}

fn agent_matches(name string, words []string) !bool {
	if words.len == 0 { return true }
	own := nativeicu.picker_text(name)!.split(' ')
	for word in words {
		if !own.any(it.starts_with(word)) { return false }
	}
	return true
}

fn (v &AgentVisit) model_words(choice json2.Any, main json2.Any) string {
	provider := source_text(choice, 'provider')
	id := source_text(choice, 'model')
	if id == '' || (id == source_text(main, 'model') && provider == source_text(main, 'provider')) {
		return ''
	}
	label := v.label(provider, id)
	return if source_safe_text(label) { label } else { id }
}

fn (v &AgentVisit) line(book &SessionBook, target SubagentTarget, row json2.Any, main json2.Any, score int) AgentLine {
	run := source_value(row, 'run')
	kind := source_kind(run)
	work := source_value(run, 'work')
	return AgentLine{
		target: target
		state: kind
		group: subagent_group(row)
		at: source_value(row, 'lastActivityAt').i64()
		start: if kind == 'busy' && work !is json2.Null { source_value(work, 'startedAt').i64() } else { i64(-1) }
		forked: 'forkedAt' in model.field(book.settings, target.conversation).as_map()
		reason: if kind == 'failed' { source_text(run, 'reason') } else { '' }
		model: v.model_words(source_value(row, 'model'), main)
		score: score
	}
}

fn (a AgentCounts) total() int { return a.failed + a.running + a.done }

// Hold the last running summary across an immediate follow-up. A closed
// list or a worker step must not extend the timer. Empty always wins.
fn (mut v AgentVisit) settle(counts AgentCounts, now i64) i64 {
	if counts.running > 0 || counts.total() == 0 || v.held.running == 0 {
		v.held = counts
		v.until = 0
	} else {
		if counts != v.counts { v.until = now + 1500 }
		if now >= v.until {
			v.held = counts
			v.until = 0
		}
	}
	v.counts = counts
	return if v.until > now { v.until - now } else { i64(0) }
}

// now is host time in milliseconds. Refresh after the returned delay
// even if the worker has emitted no further events.
pub fn (p SubagentList) view(input SubagentDisplay, now i64) !SubagentFrame {
	mut v := p.visit
	v.base.gate.lock()
	defer { v.base.gate.unlock() }
	if !work_clock(now) || (input.menu && input.list) || input.query.len > 8192
		|| input.query.contains('\x00') { return error(owner_invalid) }
	fold := nativeicu.picker_text(input.query)!
	words := if fold == '' { []string{} } else { fold.split(' ') }
	book := v.book(false)!
	main := source_value(model.field(book.listed, model.str_field(book.profile, 'main')), 'model')
	mut counts := AgentCounts{}
	mut title := ''
	mut rows := []AgentLine{}
	mut hidden := []AgentLine{}
	for key, item in book.listed {
		if book.thread_name(key) == '' { continue }
		target := book.list_target(v.scope.session, key)!
		if target.archived {
			if input.list && input.expanded { hidden << v.line(book, target, item, main, 0) }
			continue
		}
		title = target.name
		match subagent_group(item) {
			1 { counts.failed++ }
			2 { counts.running++ }
			else { counts.done++ }
		}
		if !input.list && !input.menu { continue }
		mut score := 1
		if input.menu && input.query != '' {
			score = v.rank(input.query, target.name)!
			if score <= 0 { continue }
		} else if !agent_matches(target.name, words)! { continue }
		rows << v.line(book, target, item, main, score)
	}
	rows.sort_with_compare(compare_subagent_lines)
	hidden.sort_with_compare(compare_subagent_lines)
	grant := v.access(false)!
	delay := v.settle(counts, now)
	v.shown.clear()
	v.done.clear()
	v.actions = input.list && grant.archive
	if counts.total() == 0 { return SubagentFrame{} }
	for line in rows {
		v.shown[line.target.conversation] = line.target
		if line.group == 3 { v.done << line.target }
	}
	for line in hidden { v.shown[line.target.conversation] = line.target }
	bulk := input.list && contracts.sub_list_bulk(grant.archive, input.query != '', v.done.len)
	if !bulk { v.done.clear() }
	if counts.total() > 1 { title = 'Subagents' }
	return SubagentFrame{
		summary: agent_summary(title, v.held, counts.total() == 1)
		list: if input.list { v.list_html(input, rows, hidden, grant.archive, bulk, now) } else { '' }
		command: '<button type="button" data-command-row="Open subagent…" data-open-subagent>Open subagent…</button>'
		choices: if input.menu { agent_commands(rows) } else { '' }
		after_ms: delay
	}
}
