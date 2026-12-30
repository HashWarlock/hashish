module testing

import context
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field, sorted_keys, str_field }
import json2

// This opt-in test interface is for nonsecret item input. Workspace
// input is never part of a job. Only trusted code can bind or drive it.
pub struct PendingCall {
pub:
	thing     string
	workspace string
	parent    string
	kind      string
	by        string
	input     string
	attempts  int
}

pub struct PendingHook {
pub:
	run fn (PendingCall, context.Context) ! @[required]
	// Fixed public diagnostic. Never store a callback exception.
	failure string = 'made failed'
}

pub struct PendingWorkspace {
pub:
	name         string
	leaf         bool
	input_schema string = request_empty_schema
	hook         PendingHook @[required]
	setup        ?WorkspaceSetup
}

struct WorkspaceHandler {
	leaf   bool
	schema durable.RequestSchema
	hook   PendingHook
	setup  ?WorkspaceSetup
}

fn (t TestThings) registered_workspace(raw map[string]json2.Any) bool {
	d := t.service.directory or { return false }
	d.gate.lock()
	defer { d.gate.unlock() }
	return str_field(raw, 'kind') in d.settings.jobs.spaces
}

pub fn (t TestThings) bind_pending_workspaces(kinds []PendingWorkspace, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	mut entries := map[string]WorkspaceHandler{}
	if kinds.len > 128 { return error('invalid/makeCatalog') }
	for k in kinds {
		if !make_kind_name(k.name) || k.name in entries || workspace_maker(k.name)
			|| !directory_name(k.hook.failure) {
			return error('invalid/makeCatalog')
		}
		schema := thing_args(k.input_schema)!
		if str_field(schema, 'type') != 'object' { return error('invalid/makeCatalog') }
		entries[k.name] = WorkspaceHandler{k.leaf, durable.request_schema(json2.Any(schema))!, k.hook, k.setup}
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut jobs := d.settings.jobs
	jobs.spaces = entries
	jobs.version++
	jobs.signal()
}

fn (mut v PeopleView) put_pending(id string, at string, parent string, kind string, input string) ! {
	mut job := {
		'thing':     json2.Any(id)
		'workspace': at
		'attempts':  0
		'of':        if parent == '' { 'thing' } else { 'workspace' }
		'kind':      kind
		'running':   false
		'streak':    0
	}
	if parent == '' {
		job['input'] = json2.Any(thing_args(input)!)
	} else {
		job['parent'] = parent
	}
	v.docs['made/' + id] = json2.Any(job)
}

fn (v &PeopleView) pending_call(key string, row map[string]json2.Any) !PendingCall {
	id := str_field(row, 'thing')
	group := str_field(row, 'of')
	workspace := group == 'workspace'
	at := str_field(row, 'workspace')
	kind := str_field(row, 'kind')
	parent := str_field(row, 'parent')
	attempts := people_time(field(row, 'attempts'))!
	streak := people_time(field(row, 'streak'))!
	if group !in ['thing', 'workspace'] || !item_id(id) || key != 'made/' + id || !label(at)
		|| !make_kind_name(kind) || row.len != 8 + int('error' in row)
		|| field(row, 'running') !is bool || attempts > 2147483647 || streak > 4
		|| !contracts.pending_record(int(attempts), int(streak), field(row, 'running').bool(), 'error' in row)
		|| ('error' in row && !directory_name(str_field(row, 'error'))) {
		return error(unavailable)
	}
	target := if workspace { v.live_place(id) } else { v.live_place(v.item_home(id)) }
	if !contracts.pending_shape(workspace, 'input' in row, 'parent' in row, target, kind == v.row_kind(id)) {
		return error(unavailable)
	}
	mut input := ''
	mut by := ''
	if workspace {
		line := v.row('workspace/' + id)!
		if at != id || parent == id || !label(parent) || field(line, 'registered') != json2.Any(true) {
			return error(unavailable)
		}
		by = encode(field(line, 'madeBy'))
	} else {
		if field(row, 'input') !is map[string]json2.Any { return error(unavailable) }
		input = encode(field(row, 'input'))
		line := v.row('thing/' + id)!
		if 'retire' !in line && 'makeRequest' !in line { return error(unavailable) }
		by = encode(field(line, 'by'))
	}
	return PendingCall{id, at, parent, kind, by, input, int(attempts)}
}

fn (v &PeopleView) pending_keys() []string {
	mut ids := []string{}
	for key, raw in v.docs {
		if key.starts_with('made/') && 'of' in raw.as_map() { ids << key }
	}
	return sorted_keys(ids)
}
