module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

// A workspace maker returns inert descriptions. Only local registrations
// can provide the hooks for a part or for cleaning it up.
pub struct WorkspacePart {
pub:
	kind  string
	name  string
	input string = '{}'
	fixed bool
}

pub struct WorkspaceSetup {
pub:
	prepare fn (MakePreparation, context.Context) ![]WorkspacePart @[required]
	deleted fn (string, context.Context) !                         @[required]
}

struct WorkspaceStart {
	prep    MakePreparation
	by      json2.Any
	version u64
	items   u64
	epoch   u64
	leaf    bool
	setup   ?WorkspaceSetup
}

struct StartedPart {
	prep  MakePreparation
	kind  MakeKind
	fixed bool
}

fn (mut v PeopleView) journal_part(id string, kind string, workspace bool) ! {
	mut record := make_journal(id, kind).as_map().clone()
	if workspace { record['space'] = true }
	if make_pending_prefix + id in v.docs || v.known(id) { return error(unavailable) }
	v.docs[make_pending_prefix + id] = json2.Any(record)
	v.validate()!
}

fn (d &PeopleDirectory) begin_workspace(args map[string]json2.Any, ctx context.Context) !WorkspaceStart {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut s := d.settings
	if !d.delivery_live(ctx) || s.request_restore != '' { return error(unavailable) }
	kind := str_field(args, 'kind')
	entry := s.jobs.spaces[kind] or { return error('invalid/makeKind') }
	at := str_field(args, 'workspace')
	by := field(args, 'by')
	if args.len != 5 || !directory_name(str_field(args, 'name')) || by !is map[string]json2.Any || by.as_map().len != 2
		|| !thing_key(by, false)!.starts_with('plugin/') {
		return error('invalid/args')
	}
	entry.schema.validate('input', field(args, 'input')) or { return error('invalid/makeInput') }
	mut v := d.question_snapshot()!
	if !v.live_place(at) || v.workspace_ids().len >= 128 { return error('invalid/args') }
	if !v.can_hold(at) { return error('invalid/leafHoldsNoWorkspaces') }
	id := v.new_id()!
	if v.known(id) { return error(unavailable) }
	if entry.setup != none {
		v.journal_part(id, kind, true)!
		d.publish(v, ctx)!
		s.delivering[make_pending_prefix + id] = true
	}
	p := MakePreparation{ thing: id, workspace: at, kind: kind, name: str_field(args, 'name'), input: encode(field(args, 'input')) }
	return WorkspaceStart{p, by, s.jobs.version, s.make_catalog.generation, s.restore_epoch, entry.leaf, entry.setup}
}

fn (d &PeopleDirectory) part_commit_boundary(plan WorkspaceStart, ctx context.Context) !PeopleView {
	s := d.settings
	if !d.delivery_live(ctx) || s.request_restore != '' || plan.epoch != s.restore_epoch {
		return error(unavailable)
	}
	if s.jobs.version != plan.version || s.make_catalog.generation != plan.items {
		return error('invalid/makeRefused')
	}
	v := d.question_snapshot()!
	p := plan.prep
	if !v.live_place(p.workspace) || !v.can_hold(p.workspace) || v.workspace_ids().len >= 128
		|| v.known(p.thing) || 'thing/' + p.thing in v.docs {
		return error('invalid/args')
	}
	return v
}

// Capture and check the complete list before running the first item hook.
// Rejecting a later part must not start an earlier part or its cleanup.
struct ResolvedPart {
	kind  MakeKind
	name  string
	input string
	fixed bool
}

fn (d &PeopleDirectory) resolve_parts(plan WorkspaceStart, parts []WorkspacePart, ctx context.Context) ![]ResolvedPart {
	if parts.len > 32 { return error('invalid/makePart') }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.part_commit_boundary(plan, ctx)!
	mut seen := map[string]bool{}
	mut resolved := []ResolvedPart{cap: parts.len}
	for part in parts {
		entry := v.make_catalog.kinds[part.kind] or { return error('invalid/makeKind') }
		below := entry.kind.applies_only_below || (v.config.making_rules && part.kind == 'test.preset')
		match contracts.making_location(false, below, !plan.leaf, part.kind in seen, false) {
			2 { return error('invalid/appliesOnlyBelow') }
			3 { return error('invalid/makePart') }
			else {}
		}
		if !directory_name(part.name) || entry.kind.runs != none || entry.kind.made != none
			|| entry.kind.making == none || entry.kind.deleted == none {
			return error('invalid/makePart')
		}
		v.allow_run(part.kind, '', true)!
		input := thing_args(part.input)!
		entry.full.validate('input', json2.Any(input)) or { return error('invalid/makeInput') }
		seen[part.kind] = true
		resolved << ResolvedPart{entry.kind, part.name, encode(input), part.fixed}
	}
	return resolved
}

fn (d &PeopleDirectory) begin_part(plan WorkspaceStart, part ResolvedPart, ctx context.Context) !StartedPart {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut v := d.part_commit_boundary(plan, ctx)!
	v.allow_run(part.kind.name, '', true)!
	id := v.new_id()!
	v.journal_part(id, part.kind.name, false)!
	d.publish(v, ctx)!
	mut s := d.settings
	s.delivering[make_pending_prefix + id] = true
	p := MakePreparation{ thing: id, workspace: plan.prep.thing, kind: part.kind.name, name: part.name, input: part.input }
	return StartedPart{p, part.kind, part.fixed}
}

fn (d &PeopleDirectory) consume_journal(mut v PeopleView, p MakePreparation, space bool) ! {
	key := make_pending_prefix + p.thing
	row := v.row(key)!
	if key !in d.settings.delivering || str_field(row, 'kind') != p.kind
		|| ('space' in row) != space || str_field(row, 'thing') != p.thing {
		return error(unavailable)
	}
	v.docs.delete(key)
}

fn (d &PeopleDirectory) commit_workspace(plan WorkspaceStart, parts []StartedPart, ctx context.Context) ! {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut v := d.part_commit_boundary(plan, ctx)!
	p := plan.prep
	if plan.setup != none { d.consume_journal(mut v, p, true)! }
	mut workspace := {
		'workspace':  json2.Any(p.thing)
		'parent':     p.workspace
		'name':       p.name
		'kind':       p.kind
		'madeAt':     v.now
		'madeBy':     plan.by
		'registered': true
	}
	if plan.leaf { workspace['leaf'] = true }
	v.docs['workspace/' + p.thing] = json2.Any(workspace)
	v.put_pending(p.thing, p.thing, p.workspace, p.kind, '')!
	for x in parts {
		q := x.prep
		d.consume_journal(mut v, q, false)!
		v.allow_run(q.kind, '', true)!
		mut row := {
			'thing':     json2.Any(q.thing)
			'workspace': p.thing
			'kind':      q.kind
			'name':      q.name
			'by':        plan.by
			'madeAt':    v.now
			'retire':    true
		}
		if x.fixed { row['fixed'] = true }
		if x.kind.applies_only_below { row['belowOnly'] = true }
		if x.kind.single { row['single'] = true }
		if q.kind == 'test.guard' { row['placeAtLeast'] = 'admin' }
		v.docs['thing/' + q.thing] = json2.Any(row)
		if x.kind.pending != none { v.put_pending(q.thing, p.thing, '', q.kind, q.input)! }
	}
	v.validate()!
	d.publish(v, ctx)!
}

fn (d &PeopleDirectory) end_part(p MakePreparation, cleanup fn (string, context.Context) !, committed bool) {
	if !committed {
		d.retire_make(p.thing, p.kind, cleanup, context.background()) or {}
	}
	d.release_server_make(p.thing, committed)
}

fn (t TestThings) make_pending_workspace(args map[string]json2.Any, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	plan := d.begin_workspace(args, ctx)!
	mut started := []StartedPart{}
	mut committed := false
	defer {
		for part in started.reverse() {
			if cleanup := part.kind.deleted { d.end_part(part.prep, cleanup, committed) }
		}
		if setup := plan.setup { d.end_part(plan.prep, setup.deleted, committed) }
	}
	if setup := plan.setup {
		parts := setup.prepare(plan.prep, ctx)!
		resolved := d.resolve_parts(plan, parts, ctx)!
		for part in resolved {
			x := d.begin_part(plan, part, ctx)!
			started << x
			if hook := x.kind.making { hook(x.prep, ctx)! }
		}
	}
	d.commit_workspace(plan, started, ctx)!
	committed = true
	return json2.encode(plan.prep.thing)
}
