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
	deleted ?fn (string, context.Context) !
}

struct WorkspaceStart {
	prep       MakePreparation
	by         json2.Any
	version    u64
	permit     CreatorPermit
	checkpoint ?fn (WorkspaceCheckpoint, context.Context)
	appearance ?fn (MakePreparation, context.Context) !WorkspaceAppearance
	epoch      u64
	leaf       bool
	agents     bool
	phase      int
	notify     bool
	setup      ?WorkspaceSetup
}

struct StartedPart {
	registration u64
	prep         MakePreparation
	kind         MakeKind
	fixed        bool
}

fn (mut v PeopleView) journal_part(id string, kind string, workspace bool) ! {
	mut record := make_journal(id, kind).as_map().clone()
	if workspace { record['space'] = true }
	if make_pending_prefix + id in v.docs || v.known(id) { return error(unavailable) }
	v.docs[make_pending_prefix + id] = json2.Any(record)
	v.validate()!
}

fn (d &PeopleDirectory) begin_workspace(args map[string]json2.Any, permit CreatorPermit, ctx context.Context) !WorkspaceStart {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut s := d.settings
	if !d.delivery_live(ctx) || s.request_restore != '' { return error(unavailable) }
	kind := str_field(args, 'kind')
	entry := s.jobs.spaces[kind] or { return error('invalid/makeKind') }
	if permit.version != 0 && (!entry.people || permit.version != entry.registration) {
		return error('invalid/makeRefused')
	}
	at := str_field(args, 'workspace')
	by := field(args, 'by')
	if args.len != 5 || !directory_name(str_field(args, 'name')) || by !is map[string]json2.Any
		|| by.as_map().len != 2 {
		return error('invalid/args')
	}
	entry.schema.validate('input', field(args, 'input')) or { return error('invalid/makeInput') }
	mut v := d.question_snapshot()!
	maker := thing_key(by, false)!
	if contracts.composite_maker(maker.starts_with('plugin/'), maker.starts_with('person/'), maker in v.docs) == 0 {
		return error('invalid/args')
	}
	d.check_creator(mut v, permit, by, false)!
	if !v.live_place(at) || v.workspace_ids().len >= 128 { return error('invalid/args') }
	if !v.can_hold(at) { return error('invalid/leafHoldsNoWorkspaces') }
	id := v.new_id()!
	if v.known(id) { return error(unavailable) }
	mut cleanup := false
	if setup := entry.setup { cleanup = setup.deleted != none }
	phase := contracts.composite_phase(true, entry.setup != none, cleanup)
	p := MakePreparation{
		thing:     id
		workspace: at
		kind:      kind
		name:      str_field(args, 'name')
		input:     encode(field(args, 'input'))
		person:    if maker.starts_with('person/') {
			maker.all_after('/')
		} else {
			''
		}
	}
	return WorkspaceStart{
		prep:       p
		by:         by
		permit:     permit
		version:    entry.registration
		epoch:      s.restore_epoch
		leaf:       entry.leaf
		agents:     entry.agents
		phase:      phase
		notify:     entry.hook != none
		setup:      entry.setup
		checkpoint: entry.checkpoint
		appearance: entry.appearance
	}
}

// Always check again after leaving the writer. A replacement between
// journaling and invocation must not receive the original input.
fn (d &PeopleDirectory) activate_workspace(plan WorkspaceStart, reserve bool, ctx context.Context) ! {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut v := d.part_commit_boundary(plan, true, ctx)!
	p := plan.prep
	if reserve {
		v.journal_part(p.thing, p.kind, true)!
		d.publish(v, ctx)!
		mut settings := d.settings
		settings.delivering[make_pending_prefix + p.thing] = true
	} else if plan.phase == 2 {
		d.consume_journal(mut v, p, true)!
	}
}

fn (d &PeopleDirectory) part_commit_boundary(plan WorkspaceStart, same_items bool, ctx context.Context) !PeopleView {
	s := d.settings
	if !d.delivery_live(ctx) || s.request_restore != '' { return error(unavailable) }
	mut v := d.question_snapshot()!
	p := plan.prep
	maker := thing_key(plan.by, false)!
	if contracts.composite_maker(maker.starts_with('plugin/'), maker.starts_with('person/'), maker in v.docs) == 0 {
		return error('invalid/args')
	}
	match contracts.composite_current(d.delivery_live(ctx), plan.epoch != s.restore_epoch,
		contracts.composite_binding(plan.version, s.jobs.spaces[p.kind].registration, p.kind in s.jobs.spaces), same_items, v.live_place(p.workspace),
		v.can_hold(p.workspace), v.workspace_ids().len < 128, !v.known(p.thing) && 'thing/' + p.thing !in v.docs) {
		1 { return error(unavailable) }
		2 { return error('invalid/makeRefused') }
		3 { return error('invalid/args') }
		else {}
	}
	d.check_creator(mut v, plan.permit, plan.by, true)!
	return v
}

// Capture and check the complete list before running the first item hook.
// Rejecting a later part must not start an earlier part or its cleanup.
struct ResolvedPart {
	registration u64
	kind         MakeKind
	name         string
	input        string
	fixed        bool
}

fn (d &PeopleDirectory) resolve_parts(plan WorkspaceStart, parts []WorkspacePart, ctx context.Context) ![]ResolvedPart {
	if parts.len > 32 { return error('invalid/makePart') }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.part_commit_boundary(plan, true, ctx)!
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
		if !directory_name(part.name) || entry.kind.runs != none || entry.kind.made != none {
			return error('invalid/makePart')
		}
		v.allow_run(part.kind, '', plan.permit.version == 0)!
		input := thing_args(part.input)!
		entry.full.validate('input', json2.Any(input)) or { return error('invalid/makeInput') }
		seen[part.kind] = true
		resolved << ResolvedPart{entry.registration, entry.kind, part.name, encode(input), part.fixed}
	}
	return resolved
}

fn (d &PeopleDirectory) begin_part(plan WorkspaceStart, part ResolvedPart, previous string, ctx context.Context) !StartedPart {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	makers := d.available_makers()
	current := contracts.composite_binding(part.registration, makers.kinds[part.kind.name].registration, part.kind.name in makers.kinds)
	mut v := d.part_commit_boundary(plan, current, ctx)!
	v.allow_run(part.kind.name, '', plan.permit.version == 0)!
	if previous > v.last { v.last = previous }
	id := v.new_id()!
	if contracts.composite_phase(false, part.kind.making != none, part.kind.deleted != none) == 2 {
		v.journal_part(id, part.kind.name, false)!
		if part.kind.deleted == none {
			mut record := v.row(make_pending_prefix + id)!
			record['noCleanup'] = true
			v.docs[make_pending_prefix + id] = json2.Any(record)
			v.validate()!
		}
		d.publish(v, ctx)!
		mut s := d.settings
		s.delivering[make_pending_prefix + id] = true
	}
	p := MakePreparation{ thing: id, workspace: plan.prep.thing, kind: part.kind.name, name: part.name, input: part.input }
	return StartedPart{part.registration, p, part.kind, part.fixed}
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

fn (d &PeopleDirectory) commit_workspace(plan WorkspaceStart, parts []StartedPart, options WorkspaceAppearance, ctx context.Context) ! {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	makers := d.available_makers()
	mut current := true
	for x in parts {
		name := x.prep.kind
		if !contracts.composite_binding(x.registration, makers.kinds[name].registration, name in makers.kinds) {
			current = false
			break
		}
	}
	mut v := d.part_commit_boundary(plan, current, ctx)!
	p := plan.prep
	if plan.permit.version != 0 { d.confirm_offer(v, plan.permit.intent)! }
	result := contracts.composite_publish(plan.phase, make_pending_prefix + p.thing in v.docs, true, plan.notify)
	if result == 0 { return error(unavailable) }
	if plan.phase == 2 { d.consume_journal(mut v, p, true)! }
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
	if plan.agents { workspace['agents'] = true }
	v.docs['workspace/' + p.thing] = json2.Any(workspace)
	if options.private {
		v.set_private({
			'workspace': json2.Any(p.thing)
			'private':   true
		})!
	}
	if options.quiet {
		v.docs['hidden/' + p.thing] = json2.Any({
			'workspace': json2.Any(p.thing)
		})
	}
	if options.opens_with != '' {
		target := open_target(thing_json(options.opens_with)!)!
		v.docs['opening/' + p.thing] = json2.Any({
			'workspace': json2.Any(p.thing)
			'opensWith': target
		})
	}
	maker := thing_key(plan.by, false)!
	if maker.starts_with('person/') { v.system_grant(p.thing, maker, plan.by, 'admin', 'maker') }
	if plan.agents {
		agent := json2.Any({
			'kind':    json2.Any('agent')
			'session': p.thing
		})
		v.system_grant(p.thing, 'agent/' + p.thing, agent, 'editor', 'own-agents')
	}
	if result == 2 { v.put_pending(p.thing, p.thing, p.workspace, p.kind, '')! }
	for x in parts {
		q := x.prep
		if v.known(q.thing) || 'thing/' + q.thing in v.docs { return error(unavailable) }
		phase := contracts.composite_phase(false, x.kind.making != none, x.kind.deleted != none)
		publish := contracts.composite_publish(phase, make_pending_prefix + q.thing in v.docs, true, x.kind.pending != none)
		if publish == 0 { return error(unavailable) }
		if phase == 2 { d.consume_journal(mut v, q, false)! }
		v.allow_run(q.kind, '', plan.permit.version == 0)!
		mut row := {
			'thing':     json2.Any(q.thing)
			'workspace': p.thing
			'kind':      q.kind
			'name':      q.name
			'by':        plan.by
			'madeAt':    v.now
			'retire':    x.kind.deleted != none
		}
		if x.fixed { row['fixed'] = true }
		if x.kind.applies_only_below { row['belowOnly'] = true }
		if x.kind.single { row['single'] = true }
		if q.kind == 'test.guard' { row['placeAtLeast'] = 'admin' }
		v.docs['thing/' + q.thing] = json2.Any(row)
		if maker.starts_with('person/') {
			v.system_grant(q.thing, maker, plan.by, 'admin', 'maker')
		}
		if publish == 2 { v.put_pending(q.thing, p.thing, '', q.kind, q.input)! }
	}
	v.validate()!
	d.publish(v, ctx)!
}

fn (d &PeopleDirectory) end_part(p MakePreparation, cleanup fn (string, context.Context) !, invoked bool, committed bool) {
	match contracts.composite_cleanup(true, invoked, committed) {
		1 {
			d.retire_make(p.thing, p.kind, fn (_ string, _ context.Context) ! {}, context.background()) or {}
		}
		2 { d.retire_make(p.thing, p.kind, cleanup, context.background()) or {} }
		else {}
	}
	d.release_server_make(p.thing, committed)
}

fn (t TestThings) make_pending_workspace(args map[string]json2.Any, ctx context.Context) !string {
	return t.create_workspace(args, CreatorPermit{}, ctx)!
}

fn (t TestThings) create_workspace(args map[string]json2.Any, permit CreatorPermit, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	plan := d.begin_workspace(args, permit, ctx)!
	if permit.version != 0 {
		if check := plan.checkpoint { check(.offer, ctx) }
	}
	if plan.phase == 2 { d.activate_workspace(plan, true, ctx)! }
	mut started := []StartedPart{}
	mut committed := false
	mut invoked := false
	defer {
		if setup := plan.setup {
			if cleanup := setup.deleted { d.end_part(plan.prep, cleanup, invoked, committed) }
		}
		for part in started {
			if part.kind.making != none {
				if cleanup := part.kind.deleted {
					d.end_part(part.prep, cleanup, true, committed)
				} else {
					d.end_part(part.prep, fn (_ string, _ context.Context) ! {}, false, committed)
				}
			}
		}
	}
	if plan.phase == 2 {
		if check := plan.checkpoint { check(.journal, ctx) }
	}
	d.activate_workspace(plan, false, ctx)!
	mut options := WorkspaceAppearance{}
	if setup := plan.setup {
		invoked = true
		parts := setup.prepare(plan.prep, ctx)!
		resolved := d.resolve_parts(plan, parts, ctx)!
		mut previous := plan.prep.thing
		for part in resolved {
			x := d.begin_part(plan, part, previous, ctx)!
			previous = x.prep.thing
			started << x
			if hook := x.kind.making { hook(x.prep, ctx)! }
		}
	}
	if describe := plan.appearance { options = describe(plan.prep, ctx)! }
	if check := plan.checkpoint { check(.commit, ctx) }
	d.commit_workspace(plan, started, options, ctx)!
	committed = true
	return json2.encode(plan.prep.thing)
}
