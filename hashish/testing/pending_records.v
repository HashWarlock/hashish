module testing

import context
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field, sorted_keys, str_field }
import json2
import rand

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

// Called outside the writer. Tests can pause creation to change a
// registration or authorization, without modifying the pending rows.
pub enum WorkspaceCheckpoint {
	offer
	journal
	commit
}

pub struct WorkspaceAppearance {
pub:
	private    bool
	quiet      bool
	opens_with string
}

pub struct PendingWorkspace {
	contribution string = rand.uuid_v4()
pub:
	workspace_owner string = 'pi.things'
	workspace_gone ?fn (string, context.Context) !
	name         string
	leaf         bool
	agents       bool
	people       bool
	checkpoint   ?fn (WorkspaceCheckpoint, context.Context)
	appearance   ?fn (MakePreparation, context.Context) !WorkspaceAppearance
	input_schema string = request_empty_schema
	hook         ?PendingHook
	setup        ?WorkspaceSetup
}

struct WorkspaceHandler {
	contribution string
	workspace_owner string
	workspace_gone ?fn (string, context.Context) !
	registration u64
	people       bool
	checkpoint   ?fn (WorkspaceCheckpoint, context.Context)
	appearance   ?fn (MakePreparation, context.Context) !WorkspaceAppearance
	leaf         bool
	agents       bool
	schema       durable.RequestSchema
	hook         ?PendingHook
	setup        ?WorkspaceSetup
}

fn (t TestThings) registered_workspace(raw map[string]json2.Any) bool {
	d := t.service.directory or { return false }
	d.gate.lock()
	defer { d.gate.unlock() }
	return str_field(raw, 'kind') in d.settings.jobs.spaces
}

pub fn (t TestThings) bind_pending_workspaces(kinds []PendingWorkspace, ctx context.Context) ! {
	t.install_workspaces(kinds, false, ctx)!
}

pub fn (t TestThings) bind_pending_workspace(kind PendingWorkspace, ctx context.Context) ! {
	t.install_workspaces([kind], true, ctx)!
}

fn (t TestThings) install_workspaces(kinds []PendingWorkspace, patch bool, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	mut entries := map[string]WorkspaceHandler{}
	if kinds.len > 128 { return error('invalid/makeCatalog') }
	for k in kinds {
		if !label(k.workspace_owner) || ((k.workspace_gone != none || k.setup != none)
			&& !d.host.allows_hooks(k.workspace_owner)) {
			return error('invalid/makeCatalog')
		}
		if hook := k.hook {
			if !directory_name(hook.failure) { return error('invalid/makeCatalog') }
		}
		session := k.name == 'test.session' && k.agents && k.leaf && !k.people
		if !make_kind_name(k.name) || k.name in entries || (workspace_maker(k.name) && !session)
			|| (k.people && (k.name in make_options || k.name in making_items)) {
			return error('invalid/makeCatalog')
		}
		schema := thing_args(k.input_schema)!
		if str_field(schema, 'type') != 'object' { return error('invalid/makeCatalog') }
		entries[k.name] = WorkspaceHandler{
			contribution: k.contribution
			workspace_owner: k.workspace_owner
			workspace_gone: k.workspace_gone
			leaf:       k.leaf
			agents:     k.agents
			people:     k.people
			schema:     durable.request_schema(json2.Any(schema))!
			hook:       k.hook
			setup:      k.setup
			appearance: k.appearance
			checkpoint: k.checkpoint
		}
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut jobs := d.settings.jobs
	mut installed := if patch { jobs.spaces.clone() } else { map[string]WorkspaceHandler{} }
	for name, entry in entries {
		if name in d.settings.make_catalog.kinds && (entry.people || d.settings.make_catalog.kinds[name].kind.people) {
			return error('invalid/makeCatalog')
		}
		installed[name] = WorkspaceHandler{ ...entry, registration: jobs.version + 1 }
	}
	if installed.len > 128 { return error('invalid/makeCatalog') }
	jobs.spaces = installed
	mut cleanup := false
	for kind in kinds {
		if kind.workspace_gone != none { cleanup = true }
		if setup := kind.setup {
			if setup.deleted != none { cleanup = true }
		}
	}
	d.activate_sweeps(cleanup)
	jobs.version++
	d.notify_workspace_catalog()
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
