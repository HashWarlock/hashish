module durable

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import json2
import time

const sub_unavailable = 'Subagent unavailable'
const sub_prefix = 'pi__subagents__tools__'
const sub_namespace = 'pi__subagents__tools'
const sub_management = [sub_prefix + 'config', sub_prefix + 'make', sub_prefix + 'switch']
const sub_kept = ['codemode', sub_prefix + 'send', sub_prefix + 'answer', sub_prefix + 'list']

// The embedding host owns identity, installed callbacks, model bindings
// and grants. Nothing read from a prompt or a journal installs code.
pub struct SubagentHost {
pub:
	principal   string
	product     string
	room        string
	models      []string
	// Read only for a new spawn or update that inherits the main model.
	// The resolved choice is committed with the command, never re-read on replay.
	current_model ?fn () !string
	version     int
	wait_change ?fn (SubagentCheck) bool
	authorize   fn (SubagentCheck) SubagentGrant           @[required]
	generate    fn (SubagentAddress, json2.Any) !json2.Any @[required]
}

pub struct SubagentAddress {
pub:
	id    int
	name  string
	model string
}

pub struct SubagentCheck {
pub:
	principal string
	product   string
	room      string
	child     SubagentAddress
	action    string
	target    string
}

pub struct SubagentGrant {
pub:
	member     bool
	live       bool
	loading    bool
	active     bool
	approved   bool
	use        bool
	enabled    bool
	generation i64
	expires_ms i64
}

// An empty namespace denotes a direct model tool. Only the whole
// namespace can grant a script-only tool. Every callback must tolerate
// replay with the same operation id after a process exit.
pub struct SubagentTool {
pub:
	name        string
	namespace   string
	version     int
	main_only   bool
	replay_safe bool
	accept      fn (json2.Any) bool @[required]
	execute     fn (SubagentAddress, string, json2.Any) !string @[required]
}

const mail_namespace = 'pi__agent_to_agent__messages'

pub fn (t SubagentTool) restricted_to_main() bool {
	return contracts.sub_main_only(t.main_only, t.name == mail_namespace ||
		t.name.starts_with(mail_namespace + '__'), t.namespace == mail_namespace)
}

pub struct SubagentOptions {
pub:
	name  string
	task  string
	model string
	tools ?[]string
	wait  bool
	once  bool
	// Optional JSON Schema object. Accepted only at spawn with wait or once.
	schema ?string
}

pub struct SubagentView {
pub:
	agent         SubagentAddress
	state         string
	tools         []string
	archived      bool
	last_activity int
}

pub struct SubagentResult {
	// Keep the checked value immutable across concurrent readers.
	reply   string @[skip]
	missing bool   @[skip]
pub:
	agent SubagentAddress
	state string
	text  string
}

pub struct SubagentReport {
pub:
	key   string
	from  SubagentAddress
	to    int
	state string
	text  string
}

struct SubBinding {
	host     SubagentHost
	tools    []SubagentTool
	manifest string
	issued   i64
	held     SubagentGrant
}

fn (h SubagentHost) grant(child SubagentAddress, action string, target string) SubagentGrant {
	return h.authorize(SubagentCheck{h.principal, h.product, h.room, child, action, target})
}

fn (g SubagentGrant) permits(now i64, controls bool) bool {
	return contracts.sub_access(g.member, g.live && !g.loading, g.active, g.approved, controls, g.use, g.enabled, g.generation, now, g.expires_ms)
}

// An execution thread may await a reloading reference outside the
// session lock. Never treat the previous grants as current while loading.
fn (b SubBinding) settled(a SubagentAddress, action string, target string) bool {
	h := b.host
	check := SubagentCheck{h.principal, h.product, h.room, a, action, target}
	for {
		g := h.authorize(check)
		if !g.loading { return b.fresh(g, true) }
		wait := h.wait_change or { return false }
		if time.now().unix_milli() >= b.held.expires_ms || !wait(check) { return false }
	}
	return false
}

fn (b SubBinding) fresh(g SubagentGrant, control bool) bool {
	now := time.now().unix_milli()
	return contracts.sub_current(g.permits(now, control), b.held.generation, g.generation, b.issued, now, b.held.expires_ms)
}

fn (b SubBinding) allowed(a SubagentAddress, action string, target string) bool {
	return b.fresh(b.host.grant(a, action, target), action in ['spawn', 'send', 'answer', 'update',
		'stop', 'list'])
}

fn sub_binding(host SubagentHost, tools []SubagentTool, store string, owner string) !SubBinding {
	if !model.valid_principal(host.principal) || !roomfs.valid_product(host.product)
		|| !roomfs.valid_room(host.room) || host.version <= 0 || host.models.len !in 1 .. 33 || tools.len > 31 {
		return error(sub_unavailable)
	}
	mut names := map[string]bool{}
	for name in host.models {
		if !task_label(name) || name in names { return error(sub_unavailable) }
		names[name] = true
	}
	names.clear()
	mut manifest := []json2.Any{}
	for t in tools {
		// The only installable members of this reserved namespace are
		// broker-backed management tools. A direct name cannot grant one.
		if (t.name.starts_with(sub_prefix) || t.namespace == sub_namespace) &&
			(t.name !in sub_management || t.namespace != sub_namespace) {
			return error(sub_unavailable)
		}
		if !task_label(t.name) || t.name in names || t.name == sub_namespace || t.name in [
			'reply',
			'codemode',
		]
			|| !t.replay_safe || t.version <= 0 || (t.namespace != '' && (!task_label(t.namespace)
			|| t.namespace in ['reply', 'codemode'] || t.namespace.starts_with(sub_prefix)
			|| !t.name.bytes().all(code_word(it)) || t.name[0].is_digit())) {
			return error(sub_unavailable)
		}
		names[t.name] = true
		manifest << json2.Any({
			'name':      json2.Any(t.name)
			'namespace': t.namespace
			'version':   t.version
			'mainOnly':  t.restricted_to_main()
		})
	}
	for t in tools {
		if t.namespace in names { return error(sub_unavailable) }
	}
	identity := model.digest({
		'subagents': json2.Any(1)
		'store':     store
		'owner':     owner
		'principal': host.principal
		'room':      host.room
		'product':   host.product
		'models':    model.strings_any(host.models)
		'version':   host.version
		'tools':     manifest
	})
	g := host.grant(SubagentAddress{}, 'session', store)
	now := time.now().unix_milli()
	if !g.permits(now, false) { return error(sub_unavailable) }
	return SubBinding{SubagentHost{ ...host, models: host.models.clone() }, tools.clone(), identity, now, g}
}

fn (b SubBinding) selection(inherit bool, names []string) []SubagentTool {
	mut result := []SubagentTool{}
	for t in b.tools {
		if contracts.sub_selected(t.restricted_to_main(), inherit, false, t.namespace == '', t.name in names,
			t.namespace != '' && t.namespace in names) {
			result << t
		}
	}
	return result
}

fn sub_tools(selected []SubagentTool) []string {
	mut names := selected.filter(it.namespace == '').map(it.name)
	names << sub_kept
	for t in selected {
		if t.namespace != '' && t.namespace !in names { names << t.namespace }
	}
	return names
}

fn sub_name(name string) bool {
	return name.len in 1 .. 201 && utf8.validate_str(name) && name == name.trim_space()
		&& !name.bytes().any(it < 32 || it == 127)
}

// Parent-only selectors and unknown tools can never acquire authority.
// Each product must additionally grant the actual selected operations.
fn (b SubBinding) scope(a SubagentAddress, inherit bool, names []string) !SubScope {
	if names.len > 64 || names.any(!task_label(it)) || a.model !in b.host.models {
		return error(sub_unavailable)
	}
	return SubScope{address: a, tools: b.selection(inherit, names)}
}

struct SubScope {
	address SubagentAddress
	tools   []SubagentTool
	reply   ?SubReply
}

fn (b SubBinding) current(scope SubScope) bool {
	if !b.allowed(scope.address, 'model', scope.address.model) { return false }
	if scope.reply != none && !b.allowed(scope.address, 'tool', 'reply') { return false }
	for t in scope.tools {
		if !b.allowed(scope.address, 'tool', t.name) { return false }
	}
	return b.allowed(scope.address, 'tool', 'codemode')
}
