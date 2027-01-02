module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, sha, sorted_keys, str_field }
import json2
import rand

// Registrations are local to the running plugin. Stored values survive a
// restart. A new registration never silently inherits a staged operation.
@[heap]
struct RowSettings {
mut:
	radius_gateway string
	radius_failures map[string]string
	directory_last  string
	request_restore string
	request_sending map[string]bool
	request_running bool
	ask_head        int
	make_catalog    MakeCatalog
	locks           map[string]PolicyLock
	claims          MakeQueues
	jobs            &MakeJobs = &MakeJobs{}
	restore_epoch   u64
	request_wake    chan bool = chan bool{cap: 1}
	inbox_index     map[string][]InboxMembership
	inbox_head      int
	inbox_reads     int
	declarations    map[string]RequestDeclaration
	boards_absent   bool
	extra_absent    bool
	session_absent  bool
	extra_making    ?fn (context.Context) !
	kind_versions   map[string]u64
	marks           map[string]MarkDefinition
	summaries       map[string]RowSummary
	failures        map[string]bool
	cache           map[string]json2.Any
	generation      u64
	serial          u64
	head            int
	access_revision int
	dispatches      i64
	busy            map[string]bool
	delivering      map[string]bool
	migrated        map[string]json2.Any
	epochs          map[string]u64
}

pub struct MarkSpec {
pub:
	name     string
	scalar   string
	fallback string
	rises    bool
	minimum  ?i64
	maximum  ?i64
}

@[noinit]
pub struct MarkDefinition {
	spec MarkSpec
	id   string
}

fn scalar_value(kind string, value json2.Any) bool {
	if kind == 'json' { return true }
	if kind == 'boolean' { return value is bool }
	if kind == 'string' || kind == 'nonempty' {
		return value is string && (kind == 'string' || value.len > 0)
	}
	wire := encode(value)
	if wire == '' || (!wire[0].is_digit() && wire[0] != `-`) { return false }
	if kind == 'number' { return true }
	return kind == 'integer' && wire.i64().str() == wire && wire.i64() >= -9007199254740991 && wire.i64() <= 9007199254740991
}

fn (s MarkSpec) accepts(value json2.Any) bool {
	if !scalar_value(s.scalar, value) { return false }
	if bound := s.minimum {
		if s.scalar !in ['integer', 'number'] || value.f64() < f64(bound) { return false }
	}
	if bound := s.maximum {
		if s.scalar !in ['integer', 'number'] || value.f64() > f64(bound) { return false }
	}
	return true
}

pub fn define_mark(spec MarkSpec) !MarkDefinition {
	fallback := thing_json(spec.fallback)!
	if !thing_text(spec.name) || spec.name.runes().len > 256 || !contracts.mark_definition(spec.scalar in [
		'boolean',
		'integer',
		'number',
		'string',
	], spec.scalar in ['integer', 'number'], spec.rises, spec.accepts(fallback)) {
		return error(unavailable)
	}
	return MarkDefinition{spec, rand.uuid_v4()}
}

fn (s &RowSettings) current_mark(name string) string {
	mark := s.marks[name] or { return '' }
	return mark.id
}

pub fn (t TestThings) register_marks(definitions []MarkDefinition, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	if definitions.len > 128 { return error(unavailable) }
	mut next := map[string]MarkDefinition{}
	for mark in definitions {
		if mark.id == '' || mark.spec.name in next { return error(unavailable) }
		next[mark.spec.name] = mark
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut settings := d.settings
	settings.marks = next.move()
	settings.generation++
	d.notify_workspace_catalog()
}

fn mark_key(person string, row string, mark string) string {
	return 'mark/' + person + '/' + row + '/' + sha(mark)
}

@[noinit]
pub struct PendingMark {
	store TestThings
	actor Actor
	args  string
}

pub fn (t TestThings) stage_mark(header string, at string, row string, name string, value string, ctx context.Context) !PendingMark {
	actor := t.people_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || thing_cancelled(ctx) { return error(unavailable) }
	return PendingMark{t, actor, encode({
		'workspace':   json2.Any(at)
		'row':         row
		'mark':        name
		'value':       thing_json(value)!
		'declaration': d.settings.current_mark(name)
	})}
}

pub fn (pending PendingMark) commit(ctx context.Context) ! {
	pending.store.people_as(pending.actor, 'setMark', pending.args, ctx)!
}

pub fn (t TestThings) set_mark(header string, at string, row string, name string, value string, ctx context.Context) ! {
	pending := t.stage_mark(header, at, row, name, value, ctx)!
	pending.commit(ctx)!
}

pub fn (t TestThings) mark_value(header string, at string, row string, name string, ctx context.Context) !string {
	return t.people_call(header, 'readMark', encode({
		'workspace': json2.Any(at)
		'row':       row
		'mark':      name
	}), ctx)!
}

// Raw setup query also sees retained entries with no installed declaration.
pub fn (t TestThings) stored_marks(ctx context.Context) ![]string {
	raw := t.request('storedMarks', '{}', ctx)!
	return thing_json(raw)!.as_array().map(encode(it))
}

fn (v &PeopleView) stored_marks() string {
	mut rows := map[string]json2.Any{}
	for key, value in v.docs {
		if !key.starts_with('mark/') { continue }
		row := value.as_map()
		by_name := str_field(row, 'person') + '/' + str_field(row, 'row') + '/' + str_field(row, 'mark')
		rows[by_name] = value
	}
	mut found := []json2.Any{}
	for key in sorted_keys(rows.keys()) { found << (rows[key] or { continue }) }
	return encode(json2.Any(found))
}

fn (d &PeopleDirectory) mark_action(mut v PeopleView, actor Actor, args map[string]json2.Any, read bool) !json2.Any {
	server := actor.kind == 'server'
	if args.len != (if read { 3 } else { 5 }) || (server && read) { return error(unavailable) }
	person := if server { str_field(args, 'person') } else { actor.id }
	name := str_field(args, 'mark')
	row := str_field(args, 'row')
	decl := d.settings.marks[name] or { return error(unavailable) }
	check := SettingCheck{ actor: actor, method: 'setMark', subject: person, at: str_field(args, 'workspace'), row: row, mark: name, declaration: decl.id }
	permitted := v.setting_allowed(check)!
	if !permitted { return error(unavailable) }
	spec := decl.spec
	key := mark_key(person, row, name)
	fallback := thing_json(spec.fallback)!
	old := if doc := v.docs[key] { field(doc.as_map(), 'value') } else { fallback }
	if read { return if spec.accepts(old) { old } else { fallback } }
	if 'value' !in args { return error(unavailable) }
	value := field(args, 'value')
	current := server || str_field(args, 'declaration') == decl.id
	valid := spec.accepts(value)
	numeric := spec.scalar in ['integer', 'number']
	if spec.rises && !spec.accepts(old) { return error(unavailable) }
	lower := spec.rises && valid && value.f64() < old.f64()
	same := if numeric && valid { value.f64() == old.f64() } else { value == old }
	clear := if numeric && valid { value.f64() == fallback.f64() } else { value == fallback }
	action := contracts.mark_effect(permitted, current, valid, spec.rises, lower, same, clear)
	match action {
		1 {}
		2 { v.docs.delete(key) }
		3 {
			v.docs[key] = json2.Any({
				'person': json2.Any(person)
				'row':    row
				'mark':   name
				'value':  value
			})
		}
		else { return error(unavailable) }
	}
	v.setting = check
	return json2.Any(json2.null)
}
