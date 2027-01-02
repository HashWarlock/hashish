module testing

import context
import hashish.internal.model { encode, field, str_field }
import json2
import rand
import sync

// Test data only. Workspace IDs are the fixture's allow-list, never
// paths or grants to a live product. The root is included automatically.
pub struct PeopleConfig {
pub:
	hold_radius bool // Pause automatic Radius scans for deterministic crash tests.
	radius bool // Seed the local Radius account and its two protected switches.
	workspace_jobs bool // Hold durable removal jobs until the host calls step or start.
	move_references []WorkspaceMoveReader // Trusted test plugin readers for stored choices.
	session_items []string // Optional allowlist for the session creation menu and signed writes.
	session_cleanups []string // Trusted ordered cleanup owners, also pinned in each durable row.
	session_agents bool // Create the fixed agent in the session's own commit.
	making_rules  bool // Install the optional test-making declarations and the fixed root seed.
	places        bool // Install the test Places workspace kind for agent tools.
	request_forms map[string]RequestForm
	user          string
	publishers    map[string]string // Trusted test fixture, kind to plugin ID.
	pi            string = 'pi'
	workspaces    []string
	parents       map[string]string
	invite_key    ?fn () ![]u8 // Optional host vault key loader. Returns a fresh 32-byte buffer.
	now           ?fn () i64   // Synthetic UTC milliseconds, for expiry tests only.
}

pub struct PagePerson {
pub:
	person string
	name   string
}

pub fn people_plugin(config PeopleConfig) !Plugin {
	if !label(config.pi) || config.workspaces.len > 128
		|| (config.user != '' && !directory_name(config.user)) {
		return error(unavailable)
	}
	if config.session_cleanups.len > 64 { return error(unavailable) }
	for i, name in config.session_cleanups {
		if !config.session_agents || !label(name) || name in config.session_cleanups[..i] {
			return error(unavailable)
		}
	}
	for i, name in config.session_items {
		if !config.session_agents || name in config.session_items[..i] || workspace_maker(name)
			|| name !in make_options { return error(unavailable) }
	}
	valid_request_forms(config.request_forms)!
	for kind, owner in config.publishers {
		if kind !in summary_kinds || !label(owner) { return error(unavailable) }
	}
	mut seen := {
		config.pi: true
	}
	for id in config.workspaces {
		if !label(id) || id in seen { return error(unavailable) }
		seen[id] = true
	}
	for child, parent in config.parents {
		if child !in seen || child == config.pi || parent !in seen { return error(unavailable) }
		mut at := parent
		for depth := 0; at != config.pi; depth++ {
			if depth >= config.workspaces.len || at == child { return error(unavailable) }
			at = config.parents[at] or { config.pi }
		}
	}
	return Plugin{
		name:   'pi.things'
		people: PeopleConfig{ ...config, move_references: config.move_references.clone(), session_cleanups: config.session_cleanups.clone(), session_items: config.session_items.clone(), request_forms: config.request_forms.clone(), publishers: config.publishers.clone(), workspaces: config.workspaces.clone(), parents: config.parents.clone() }
	}
}

// Like Pi's owner and person helpers, these are trusted test setup calls.
// Use Host.token('person', page.person) for an individual browser session.
pub fn (t TestThings) owner(ctx context.Context) !PagePerson {
	row := thing_args(t.request('machineOwner', '{}', ctx)!)!
	person := str_field(row, 'person')
	name := str_field(row, 'name')
	if row.len != 2 || !label(person) || !directory_name(name) { return error(unavailable) }
	return PagePerson{person, name}
}

// Each workspace is a separate write. If a later assignment is refused,
// the person and any earlier assignments remain visible to the test.
pub fn (t TestThings) person(name string, workspaces []string, role string, ctx context.Context) !PagePerson {
	rung := if role == '' { 'editor' } else { role }
	if !directory_name(name) || workspaces.len > 128 || rung !in directory_rungs {
		return error(unavailable)
	}
	manual := json2.Any({
		'kind': json2.Any('manual')
	})
	made := thing_json(t.call('createPerson', encode({
		'name':   json2.Any(name)
		'madeBy': manual
	}), ctx)!)!
	if made !is string || !label(made.str()) { return error(unavailable) }
	id := made.str()
	for workspace in workspaces {
		t.call('setRole', encode({
			'workspace': json2.Any(workspace)
			'party':     directory_party(id)
			'role':      rung
			'source':    manual
			'by':        {
				'kind':   json2.Any('plugin')
				'plugin': 'pi.testing'
			}
		}), ctx)!
	}
	return PagePerson{id, name}
}

// Administrative store operations which the curated TestThings.call
// surface deliberately omits. Only the local test author has this handle.
pub fn (t TestThings) set_source_groups(person string, source string, groups []string, ctx context.Context) ! {
	if groups.len > 100 { return error(unavailable) }
	t.request('setSourceGroups', encode({
		'person': json2.Any(person)
		'source': thing_json(source)!
		'groups': groups.map(json2.Any(it))
	}), ctx)!
}

pub fn (t TestThings) remove_member(group string, person string, ctx context.Context) ! {
	t.request('removeMember', encode({
		'group':  json2.Any(group)
		'person': person
	}), ctx)!
}

// Exercise the signed-in ownership check. Authentication is always done
// by this host. The current owner flag is read inside the write lease.
pub fn (t TestThings) set_owner(header string, person string, owner bool, ctx context.Context) ! {
	reply := t.people_call(header, 'setOwner', encode({
		'person': json2.Any(person)
		'owner':  owner
	}), ctx)!
	if reply != 'null' { return error(unavailable) }
}

@[heap]
struct PeopleDirectory {
	radius_worker &RadiusWorker = &RadiusWorker{}
	store_id string = rand.uuid_v4()
	host       &Instance
	config     PeopleConfig
	gate       &sync.Mutex         = sync.new_mutex()
	registry   &RosterRegistry     = &RosterRegistry{}
	settings   &RowSettings        = &RowSettings{}
	activities &ActivityIndex      = &ActivityIndex{}
	observers  &WorkspaceObservers = &WorkspaceObservers{}
	timer      &GrantTimer         = &GrantTimer{}
	sessions   &SessionRunners      = &SessionRunners{}
	readers    &SessionReaders     = &SessionReaders{}
	docks      &DockIndex          = &DockIndex{}
	watches    &GroupIndex         = &GroupIndex{}
	removals   &RemovalRegistry    = &RemovalRegistry{}
	sweeps     &SweepQueue         = &SweepQueue{}
}

fn people_service(s &Instance, config PeopleConfig) !ThingService {
	if s.plan.tier != 3 { return error(unavailable) }
	d := &PeopleDirectory{ host: s, config: config }
	return ThingService{
		directory: d
		invoke:    fn [d] (request ThingRequest, ctx context.Context) !string {
			return d.execute(Actor{ kind: 'server' }, request, ctx) or {
				if err.msg() in ['invalid/leafHoldsNoWorkspaces', 'invalid/appliesOnlyBelow',
					'invalid/fixedStays', 'forbidden/policyKept', 'invalid/staysPrivate', 'invalid/groupOutsideSubtree'] {
					return err
				}
				return error(unavailable)
			}
		}
		share:     fn [d] (actor Actor, request ThingRequest, ctx context.Context) !string {
			if !d.host.signed_action(actor, request.method) { return error(unavailable) }
			return d.execute(actor, request, ctx) or { return error(unavailable) }
		}
		close:     fn [d] () ! {
			d.gate.lock()
			mut registry := d.registry
			registry.closed = true
			d.removals.clear()
			d.sweeps.stop()
			d.settings.jobs.stop()
			d.settings.claims.wake_all()
			d.close_activities()
			d.end_workspace_observers()
			mut watches := d.watches
			watches.signals = map[int]&GroupSignal{}
			mut docks := d.docks
			docks.holders = map[int]&DockReader{}
			docks.scopes = map[int]&ScopeReader{}
			registry.entries = map[string]RosterRegistration{}
			syncing := d.radius_worker.started
			started := d.timer.started
			d.gate.unlock()
			if syncing {
				d.radius_worker.signal()
				_ := <-d.radius_worker.done
			}
			if started {
				d.timer.signal()
				_ := <-d.timer.done
			}
		}
	}
}

fn (d &PeopleDirectory) execute(actor Actor, request ThingRequest, ctx context.Context) !string {
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut view := d.load(request.method == 'pi')!
	args := thing_args(request.args)!
	if request.limit > 0 { return view.page(request, args)! }
	if request.method in ['readHome', 'readOpening', 'readMark'] {
		answer := if request.method == 'readMark' {
			encode(d.mark_action(mut view, actor, args, true)!)
		} else {
			view.read_opening(request.method, actor, args)!
		}
		if !d.host.signed_person(actor) || thing_cancelled(ctx) { return error(unavailable) }
		return answer
	}
	if request.method == 'madePending' {
		if args.len != 0 || actor.kind != 'server' { return error(unavailable) }
		return view.made_snapshot()!
	}
	if request.method == 'storedMarks' {
		if args.len != 0 || actor.kind != 'server' { return error(unavailable) }
		return view.stored_marks()
	}
	if request.method == 'inviteLink' {
		answer := view.show_link(args, actor)!
		if actor.kind != 'server' && !d.host.signed_person(actor) { return error(unavailable) }
		return encode(answer)
	}
	if request.method == 'shareGroups' {
		if args.len != 1 { return error(unavailable) }
		return json2.encode(view.share_groups(actor, str_field(args, 'workspace'))!)
	}
	if request.method == 'groupChoices' {
		return view.group_read(actor, args)!
	}
	if request.method == 'offeredWorkspaces' {
		if args.len != 0 || !d.host.signed_action(actor, request.method) {
			return error(unavailable)
		}
		return view.offered_sites(actor)!
	}
	if request.method in ['shareRows', 'locatePerson', 'childCounts'] {
		answer := view.workspace_share(actor, request.method, args)!
		if !d.host.signed_person(actor) || thing_cancelled(ctx) { return error(unavailable) }
		return answer
	}
	if request.method == 'sessionGrants' || request.method == 'scopeAccess' {
		if args.len != 1 || !d.host.signed_action(actor, request.method) {
			return error(unavailable)
		}
		if request.method == 'scopeAccess' {
			return json2.encode(view.scope_access(actor, str_field(args, 'workspace'))!)
		}
		return json2.encode(view.session_grants(actor, str_field(args, 'session'))!)
	}
	if request.method == 'itemRole' {
		if args.len != 2 { return error(unavailable) }
		return json2.encode(view.on_item(view.projection(actor)!, str_field(args, 'workspace'), str_field(args, 'thing'))!)
	}
	if request.method in ['resolveRole', 'groupAccess'] {
		return view.policy_read(actor, request.method, args)!
	}
	if request.method == 'machineOwner' {
		owner := view.row('person/' + view.machine)!
		return encode({
			'person': json2.Any(view.machine)
			'name':   field(owner, 'name')
		})
	}
	answer := if request.method == 'pi' {
		view.record_declarations(d.config.request_forms)!
		view.validate()!
		json2.Any(d.config.pi)
	} else if request.method in ['setOpensWith', 'setDefaultApp', 'offerDefaultApp'] {
		view.write_opening(request.method, actor, args)!
	} else if request.method == 'setMark' {
		d.mark_action(mut view, actor, args, false)!
	} else if request.method == 'commitFacts' {
		if actor.kind != 'server' { return error(unavailable) }
		d.commit_facts(mut view, args)!
	} else if request.method == 'setFacts' {
		if actor.kind != 'server' { return error(unavailable) }
		d.set_facts(mut view, args)!
	} else if request.method in ['make', 'remove', 'removeWorkspace', 'cutWorkspace', 'sweepCuts',
		'setArchived', 'rename', 'move', 'setSwitch', 'setDefaults', 'moveWorkspace', 'moveReport',
		'makeWorkspace', 'renameWorkspace'] {
		if actor.kind != 'server' { return error(unavailable) }
		view.item_operation(request.method, args)!
	} else if request.method in ['removePerson', 'offerRole'] {
		view.party_change(actor, request.method, args)!
	} else if request.method == 'createInvite' {
		view.issue_link(args, actor)!
	} else if request.method == 'redeemInvite' {
		view.redeem_link(args, actor)!
	} else if request.method == 'revokeInvite' {
		view.revoke_link(args, actor)!
	} else if request.method == 'spendInvite' {
		view.spend_link(args, actor)!
	} else if request.method == 'deleteEverythingFrom' {
		view.delete_source(args, actor)!
	} else if request.method in ['connectRoster', 'syncPluginPeople', 'syncPluginGroups', 'verifyRoster',
		'disconnectRoster'] {
		if actor.kind != 'server' { return error(unavailable) }
		view.roster_operation(request.method, args)!
	} else {
		view.change(request.method, args, actor)!
	}
	if view.retired.len > 0 {
		view.retire_recipients()!
		view.record_removals()!
	}
	if request.method != 'pi' { view.validate()! }
	d.publish(view, ctx)!
	mut registry := d.registry
	registry.entries = view.sources
	if view.retired.len != 0 {
		mut host := d.host
		host.revoke_retired(view.retired)
	}
	if request.method == 'pi' {
		mut settings := d.settings
		if settings.head == 0 && view.before.revision > 0 {
			settings.head = view.before.revision
			settings.access_revision = settings.head
		}
		settings.cache = view.docs.clone()
		d.refresh_locks(false, view.now)
		d.index_session_agents(view)
		settings.directory_last = view.last
		settings.declarations = view.declarations.clone()
		d.expire_due(ctx, true)!
		d.schedule_radius()
	}
	return encode(answer)
}
