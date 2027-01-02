module testing

import context
import encoding.utf8
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.roomroles
import hashish.internal.model { digest, encode, field, sha, str_field, valid_uuid }
import json2
import rand
import time

const directory_object = 'people'
const directory_rungs = ['viewer', 'participant', 'editor', 'admin']

// Rows never change in place. A failed operation discards the whole
// proposed revision, including changes a provider made to several groups.
struct PeopleView {
	locks           map[string]PolicyLock
	removal_worker  bool
	make_catalog    MakeCatalog
	boards_absent   bool
	extra_absent    bool
	session_absent  bool
	config          PeopleConfig
	before          chord.Snapshot
	access_revision int
	now             i64
mut:
	creators         map[string]roomroles.CreationKind
	sources          map[string]RosterRegistration
	publisher        ?SessionPublisher
	finishing        ?&SessionPass
	retired          []string
	setting          ?SettingCheck
	withdrawal       ?Withdrawal
	intent           ?GroupIntent
	link_intent      ?LinkIntent
	party_intent     ?PartyIntent
	private_parent   ?PrivateParent
	radius_intent    ?RadiusIntent
	workspace_intent ?WorkspaceIntent
	request_intent   ?RequestIntent
	elevation_intent ?ElevationIntent
	make_intent      ?MakeIntent
	declarations     map[string]RequestDeclaration
	deadline         i64
	machine          string
	last             string
	docs             map[string]json2.Any
}

fn directory_name(name string) bool {
	return name.len in 1 .. 801 && utf8.validate_str(name) && name.runes().len <= 200
		&& !name.contains('\x00')
}

fn directory_id(id string) bool {
	return valid_uuid(id) && id[14] == `7` && id[19] in [`8`, `9`, `a`, `b`]
}

fn directory_party(id string) json2.Any {
	return json2.Any({
		'kind':   json2.Any('person')
		'person': id
	})
}

fn member_key(group string, person string, source string) string {
	return 'member/' + group + '/' + person + '/' + sha(source)
}

fn role_key(at string, party string) string {
	return 'role/' + at + '/' + party
}

fn (v &PeopleView) row(name string) !map[string]json2.Any {
	data := v.docs[name] or { return error(unavailable) }
	if data !is map[string]json2.Any { return error(unavailable) }
	return data.as_map()
}

fn (v &PeopleView) known(workspace string) bool {
	return workspace == v.config.pi || ((workspace in v.config.workspaces || 'workspace/' + workspace in v.docs) && 'removed/' + workspace !in v.docs)
}

fn (v &PeopleView) owner_flag(id string) bool {
	doc := v.docs['person/' + id] or { return false }
	return field(doc.as_map(), 'owner') == json2.Any(true)
}

fn (mut v PeopleView) new_id() !string {
	// Across a restart, the most recent durable ID is the lower bound.
	// Refuse a clock rollback instead of returning out-of-order IDs.
	mut sequence := rand.new_uuid_v7_session()
	for attempt in 0 .. 5 {
		id := sequence.next()
		if id > v.last {
			v.last = id
			return id
		}
		if attempt < 4 { time.sleep(time.millisecond) }
	}
	return error(unavailable)
}

fn (mut v PeopleView) bootstrap() ! {
	v.machine = v.new_id()!
	user := v.config.user
	name := if user == '' { 'Owner' } else { user.capitalize() }
	v.docs['machine'] = json2.Any({
		'person':     json2.Any(v.machine)
		'pi':         v.config.pi
		'parents':    v.config.parent_digest()
		'workspaces': v.config.workspaces.map(json2.Any(it))
	})
	v.docs['person/' + v.machine] = json2.Any({
		'person': json2.Any(v.machine)
		'name':   name
		'owner':  true
		'madeBy': {
			'kind':   json2.Any('plugin')
			'plugin': 'pi.things'
		}
	})
	v.owner_grant(v.machine)
	if v.config.making_rules { v.install_making_seed()! }
}

fn (d &PeopleDirectory) load(opening bool) !PeopleView {
	snapshot := chord.read(d.host.tree.dirs.state, record_scope, directory_object)!
	mut view := PeopleView{ locks: d.settings.locks, config: d.config, before: snapshot, removal_worker: d.sweeps.cancel != none, make_catalog: d.available_makers(), boards_absent: d.settings.boards_absent, extra_absent: d.settings.extra_absent, session_absent: d.settings.session_absent, access_revision: contracts.fact_cursor(d.settings.head, snapshot.revision, d.settings.access_revision), now: d.config.clock()!, docs: snapshot.docs.clone(), declarations: d.settings.declarations.clone(), sources: d.registry.entries.clone() }
	if snapshot.revision == 0 {
		if !opening || snapshot.docs.len != 0 { return error(unavailable) }
		view.bootstrap()!
	} else {
		view.machine = str_field(view.row('machine')!, 'person')
	}
	if opening && d.config.radius && snapshot.revision == 0 { view.install_radius()! }
	if opening { view.upgrade_session_work()! }
	view.validate()!
	if opening && snapshot.revision > 0 { view.suspend_roster('')! }
	return view
}

fn (v &PeopleView) validate_role(name string, row map[string]json2.Any) ! {
	at := str_field(row, 'at')
	party := thing_key(field(row, 'party'), true)!
	role := str_field(row, 'role')
	extras := field(row, 'extras')
	home := if v.known(at) { at } else { v.item_home(at) }
	if row.len != 6 || !v.known(home) || !v.permitted_party(home, party)
		|| name != role_key(at, party) || (role != 'none' && role !in directory_rungs)
		|| extras !is []json2.Any || extras.as_array().len != 0 {
		return error(unavailable)
	}
	source := thing_key(field(row, 'source'), false)!
	by := thing_key(field(row, 'by'), false)!
	if source.starts_with('system/') || by.starts_with('system/') {
		if source == 'system/own-agents' {
			if by != source || party != 'agent/' + at || role != 'editor' || (str_field(v.workspace_row(at), 'kind') != 'test.session' && field(v.workspace_row(at), 'agents') != json2.Any(true)) {
				return error(unavailable)
			}
			return
		}
		if by != source || role != 'admin' || !party.starts_with('person/') {
			return error(unavailable)
		}
		if source == 'system/maker' {
			maker := if v.known(at) {
				field(v.row('workspace/' + at)!, 'madeBy')
			} else {
				field(v.row('thing/' + at)!, 'by')
			}
			if maker != field(row, 'party') {
				return error(unavailable)
			}
		} else if source != 'system/owner' || at != v.config.pi || !v.owner_flag(party.all_after('/')) {
			return error(unavailable)
		}
	}
}

fn (mut v PeopleView) validate() ! {
	meta := v.row('machine')!
	if v.docs.len !in 3 .. 4097 || !directory_id(v.machine) || meta.len != 4
		|| str_field(meta, 'parents') != v.config.parent_digest()
		|| str_field(meta, 'person') != v.machine || str_field(meta, 'pi') != v.config.pi
		|| field(meta, 'workspaces') != json2.Any(v.config.workspaces.map(json2.Any(it)))
		|| !v.owner_flag(v.machine) {
		return error(unavailable)
	}
	if v.config.making_rules && making_seed_key !in v.docs { return error(unavailable) }
	if v.config.radius != (radius_key in v.docs) { return error(unavailable) }
	v.validate_lines()!
	mut sweeping := map[string]bool{}
	mut roster_members := 0
	mut slots := map[string]bool{}
	for key, data in v.docs {
		if key == 'machine' { continue }
		if data !is map[string]json2.Any { return error(unavailable) }
		row := data.as_map()
		person := str_field(row, 'person')
		group := str_field(row, 'group')
		if key.starts_with('person/') {
			flag := field(row, 'owner')
			if row.len != 4 || !directory_id(person) || key != 'person/' + person || flag !is bool
				|| !directory_name(str_field(row, 'name')) {
				return error(unavailable)
			}
			source := thing_key(field(row, 'madeBy'), false)!
			if person == v.machine && source != 'plugin/pi.things' { return error(unavailable) }
			role := v.docs[role_key(v.config.pi, key)] or { json2.Any(map[string]json2.Any{}) }
			assignment := role.as_map()
			system := str_field(field(assignment, 'source').as_map(), 'kind') == 'system'
			if !contracts.people_owner_row(person == v.machine, flag, system,
				str_field(assignment, 'role') == 'admin', enrolled_person(source)) {
				return error(unavailable)
			}
			if person > v.last { v.last = person }
		} else if key.starts_with('group/') {
			if row.len != 3 || !known_group_id(group) || key != 'group/' + group
				|| 'person/' + group in v.docs || !directory_name(str_field(row, 'name')) {
				return error(unavailable)
			}
			v.manager(field(row, 'managedBy'))!
			scope := synced_manager(field(row, 'managedBy'))
			if (scope != '') != roster_id(group) || (scope != '' && group.all_before_last('/') != scope) {
				return error(unavailable)
			}
			if directory_id(group) && group > v.last { v.last = group }
		} else if key.starts_with('member/') {
			source := thing_key(field(row, 'source'), false)!
			scope := synced_manager(field(row, 'source'))
			if scope != '' {
				roster_members++
				if roster_members > 256 || !roster_id(group) || group.all_before_last('/') != scope {
					return error(unavailable)
				}
			}
			if 'by' in row {
				if !source.starts_with('invite/') { return error(unavailable) }
				link_maker(field(row, 'by'))!
			}
			if row.len != 3 + int('by' in row) || key != member_key(group, person, source)
				|| 'person/' + person !in v.docs || 'group/' + group !in v.docs {
				return error(unavailable)
			}
		} else if key.starts_with('invite/') {
			v.validate_link(key, row)!
		} else if key.starts_with('enrollment/') {
			v.validate_enrollment(key, row)!
		} else if key.starts_with('role/') {
			v.validate_role(key, row)!
		} else if key.starts_with('detached/') {
			v.validate_detached(key, row)!
		} else if key == 'home' || key.all_before('/') in ['opening', 'mark', 'form', 'facts'] {
			v.validate_row_setting(key, row)!
		} else if key.starts_with(place_receipt_prefix) {
			validate_place_receipt(key, row)!
		} else if key == run_rules_key {
			validate_run_rules(row)!
		} else if key == radius_key {
			v.validate_radius(row)!
		} else if key == policy_locks_key {
			validate_policy_requests(row)!
		} else if key == policy_keeps_key {
			validate_policy_keeps(row)!
		} else if key == policy_version_key {
			version := people_time(field(row, 'generation'))!
			if row.len != 1 || version < 2 || version > max_int { return error(unavailable) }
		} else if key == make_limits_key {
			validate_make_limits(row)!
		} else if key == 'archiveClock' {
			if row.len != 1 || v.archive_watermark()! <= 0 { return error(unavailable) }
		} else if key.starts_with(make_pending_prefix) {
			v.validate_preparation(key, row)!
		} else if key.starts_with('made/') {
			v.made_task(key)!
		} else if workspace_job(key) {
			job := v.workspace_job_row(key)!
			for id, _ in job.nodes {
				if id in sweeping { return error(unavailable) }
				sweeping[id] = true
				if directory_id(id) && id > v.last { v.last = id }
			}
			if directory_id(job.id) && job.id > v.last { v.last = job.id }
		} else if key.starts_with(removal_prefix) {
			batch := v.removal_row(key)!
			if batch.people.last() > v.last { v.last = batch.people.last() }
		} else if key.starts_with('seed/') {
			v.validate_seed(key, row)!
		} else if key.starts_with(end_prefix) {
			v.validate_end(key, row)!
		} else if key.starts_with(approval_prefix) {
			v.validate_approval(key, row)!
		} else if key.starts_with('elevation/') {
			v.validate_elevation(key, row)!
		} else if key.starts_with('switch/') || key.starts_with('hidden/') {
			v.validate_switch(key, row)!
		} else if key.starts_with(work_prefix) {
			id := key.all_after('/')
			record := v.session_record(id)!
			if record.agent > v.last { v.last = record.agent }
		} else if key.starts_with('thing/') {
			v.validate_item(key, row)!
			kind := str_field(row, 'kind')
			slot := str_field(row, 'workspace') + '/' + kind
			if kind == session_agent_kind && work_prefix + str_field(row, 'workspace') !in v.docs {
				return error(unavailable)
			}
			single := kind == session_agent_kind || v.single_kind(kind) || field(row, 'single') == json2.Any(true)
			if slot in slots && (single || slots[slot]) { return error('invalid/oneHere') }
			slots[slot] = single
		} else if key.starts_with('workspace/') {
			v.validate_workspace(key, row)!
		} else if key.starts_with(request_form_prefix) {
			validate_form_record(key, row)!
		} else if key.starts_with('request/') {
			v.validate_question(key, row)!
		} else if key.starts_with('archive/') || key.starts_with('removed/') {
			v.validate_line(key, row)!
		} else if key.starts_with('private/') {
			at := str_field(row, 'workspace')
			if row.len != 1 || key != 'private/' + at || !v.known(at) || at == v.config.pi {
				return error(unavailable)
			}
		} else {
			return error(unavailable)
		}
	}
}

fn (d &PeopleDirectory) publish(view PeopleView, ctx context.Context) ! {
	mut put := map[string]json2.Any{}
	mut remove := []string{}
	for name, row in view.docs {
		if previous := view.before.docs[name] {
			if row == previous { continue }
		}
		put[name] = row
	}
	for name, _ in view.before.docs {
		if name !in view.docs { remove << name }
	}
	if put.len + remove.len == 0 { return }
	host := d.host
	publisher := view.publisher
	finishing := view.finishing
	setting := view.setting
	withdrawal := view.withdrawal
	intent := view.intent
	link_intent := view.link_intent
	party_intent := view.party_intent
	private_parent := view.private_parent
	radius_intent := view.radius_intent
	workspace_intent := view.workspace_intent
	request_intent := view.request_intent
	elevation_intent := view.elevation_intent
	make_intent := view.make_intent
	snapshot := view.before
	deadline := view.deadline
	opened := view.now
	config := d.config
	revision := view.before.revision
	count := view.docs.len
	edits := put.len + remove.len
	hash := digest(json2.Any([json2.Any(revision), json2.Any(put),
		json2.Any(remove.map(json2.Any(it)))]))
	next_end := view.nearest_end()!
	chord.commit_checked(host.tree.dirs.state, record_scope, directory_object, revision,
		rand.uuid_v4(), hash, put, remove, fn [host, ctx, revision, count, edits, deadline, opened, config, intent, link_intent, party_intent, snapshot, withdrawal, d, setting, private_parent, radius_intent, workspace_intent, request_intent, elevation_intent, make_intent, publisher, finishing] () ! {
			if writer := publisher { writer.check_commit()! }
			if retiring := finishing {
				if !retiring.approved() { return error(unavailable) }
			}
			// Re-evaluate the pre-write roles at the actual commit time.
			// A deletion may legitimately remove the manager's own grant.
			if op := elevation_intent {
				turn := PeopleView{ config: config, now: config.clock()!, before: snapshot, docs: snapshot.docs }
				d.elevation_boundary(op, turn, opened)!
			}
			if op := make_intent {
				turn := PeopleView{ locks: d.settings.locks, config: config, make_catalog: d.available_makers(), now: config.clock()!, before: snapshot, docs: snapshot.docs }
				d.make_boundary(op, turn, opened, ctx)!
			}
			if op := request_intent {
				turn := PeopleView{ locks: d.settings.locks, config: config, make_catalog: d.available_makers(), now: config.clock()!, before: snapshot, docs: snapshot.docs }
				d.question_boundary(op, turn, opened)!
			}
			if parent := private_parent {
				turn := PeopleView{ config: config, now: config.clock()!, before: snapshot, docs: snapshot.docs }
				if turn.now < opened { return error(unavailable) }
				turn.confirm_private(parent)!
			}
			if operation := radius_intent {
				d.radius_boundary(snapshot.docs, operation, ctx)!
			}
			if operation := workspace_intent {
				turn := PeopleView{ locks: d.settings.locks, creators: d.registered_choices(), config: config, now: config.clock()!, before: snapshot, docs: snapshot.docs, boards_absent: d.settings.boards_absent, extra_absent: d.settings.extra_absent, session_absent: d.settings.session_absent }
				d.workspace_boundary(operation, turn, opened)!
			}
			if s := setting {
				turn := PeopleView{ config: config, now: config.clock()!, before: snapshot, docs: snapshot.docs }
				d.setting_turn(s, turn, opened)!
			}
			if check := intent {
				now := config.clock()!
				turn := PeopleView{ config: config, before: snapshot, now: now, docs: snapshot.docs }
				if !contracts.group_turn(opened, now, host.signed_action(check.actor, check.method),
					turn.allowed(check)!) {
					return error(unavailable)
				}
			}
			if w := withdrawal {
				now := config.clock()!
				old := PeopleView{ config: config, before: snapshot, now: now, docs: snapshot.docs }
				if !contracts.session_withdraw(host.signed_action(w.actor, 'takeBack'), old.live_place(w.at),
					old.may_withdraw(w)!, opened, now) {
					return error(unavailable)
				}
			}
			if party := party_intent {
				now := config.clock()!
				prewrite := PeopleView{ config: config, before: snapshot, now: now, docs: snapshot.docs }
				if !contracts.group_turn(opened, now, host.signed_action(party.actor, party.method),
					prewrite.party_allowed(party)!) {
					return error(unavailable)
				}
			}
			if link := link_intent {
				now := config.clock()!
				prewrite := PeopleView{ config: config, before: snapshot, now: now, docs: snapshot.docs }
				signed := link.actor.kind == 'server' || host.signed_person(link.actor)
				if !contracts.link_turn(opened, now, link.expires, link.redeem, signed, prewrite.link_authority(link)!) {
					return error(unavailable)
				}
			}
			if deadline != 0 {
				now := config.clock()!
				if now < opened || !contracts.workspace_elevation(now, deadline) {
					return error(unavailable)
				}
			}
			if !contracts.people_publish(host.live(), host.tree.intact(), thing_cancelled(ctx),
				revision, count, edits) {
				return error(unavailable)
			}
		})!
	mut settings := d.settings
	quiet := contracts.fact_quiet(settings.head, revision, edits, remove.len == 0 && put.keys().all(it.starts_with('facts/')))
	settings.head = revision + 1
	if !quiet { settings.access_revision = settings.head }
	if request_access_changed(snapshot.docs, put, remove) {
		settings.ask_head = settings.head
	}
	settings.serial++
	for key in put.keys() {
		if key.starts_with('facts/') { settings.migrated.delete(key.all_after('/')) }
	}
	for key in remove {
		if key.starts_with('facts/') {
			id := key.all_after('/')
			settings.migrated.delete(id)
			for kind in summary_kinds { settings.failures.delete(kind + '/' + id) }
		}
	}
	settings.cache = view.docs.clone()
	if policy_version_key in put {
		d.refresh_locks(false, view.now)
		mut pulse := d.host.policies
		pulse.signal()
	}
	if d.config.session_agents {
		if put.keys().any(it.starts_with('thing/')) || remove.any(it.starts_with('thing/')) {
			d.index_session_agents(view)
		}
		if !quiet { d.refresh_session_readers(view) }
		if pass := d.sessions.pass {
			for key, data in put {
				if key.starts_with(work_prefix) && field(data.as_map(), 'retiring') == json2.Any(true) {
					pass.signal()
					break
				}
			}
		}
	}
	settings.directory_last = view.last
	settings.jobs.changed(put, remove)
	if put.keys().any(workspace_job(it)) { d.sweeps.signal() }
	for key in remove {
		if key.starts_with('thing/') && make_pending_prefix + key.all_after('/') in settings.cache {
			id := key.all_after('/')
			if id in settings.jobs.active {
				d.clear_running_item(id)
			} else {
				d.schedule_item_cleanup(id)
			}
		}
	}
	if settings.request_running && (put.keys().any(it.starts_with('request/') || it.starts_with(end_prefix))
		|| remove.any(it.starts_with('request/'))) {
		settings.wake_request_bridge()
	}
	d.notify_activities(put, remove, quiet)
	d.notify_workspace_observers(view, put, remove)
	if !quiet { d.advance_groups(view, put, remove) }
	d.schedule_grants(next_end)
	d.radius_changes(view, put, remove)
}
