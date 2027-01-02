module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import os
import time

@[heap]
struct MembershipTime {
mut:
	now  i64 = 100
	step i64
}

fn group_host(mut clock MembershipTime) !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'ann'
			workspaces: ['family', 'club', 'notes', 'place']
			parents:    {
				'notes': 'family'
			}
			now:        fn [mut clock] () i64 {
				stamp := clock.now
				clock.now += clock.step
				return stamp
			}
		})!]
	})!
}

fn group_id(t TestThings, workspace string, name string) !string {
	args := encode({
		'workspace': json2.Any(workspace)
		'name':      name
	})
	return thing_json(t.call('makeWorkspaceGroup', args, context.background())!)!.str()
}

fn group_role(t TestThings, at string, kind string, id string, role string) ! {
	mut request := {
		'workspace': json2.Any(at)
		'party':     json2.Any({
			'kind': json2.Any(kind)
			kind:   id
		})
	}
	if role == '' {
		t.call('unsetRole', encode(request), context.background())!
		return
	}
	request['role'] = role
	request['source'] = json2.Any({
		'kind': json2.Any('manual')
	})
	request['by'] = request['source']!
	t.call('setRole', encode(request), context.background())!
}

fn group_revision(host Host) !int {
	return chord.read(host.runtime.dirs.state, record_scope, directory_object)!.revision
}

fn group_header(h Host, person string) !string {
	return 'Bearer ' + h.token('person', person)!
}

fn group_member_source(store TestThings, group string, person string, source string) ! {
	store.call('addToGroup', encode({
		'person': json2.Any(person)
		'group':  group
		'source': thing_json(source)!
	}), context.background())!
}

fn test_group_sessions_follow_permissions_picker_and_member_provenance() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	store := host.things_store(ctx)!
	owner := group_header(host, store.owner(ctx)!.person)!
	ann := store.person('Ann', ['family'], 'admin', ctx)!.person
	leo := store.person('Léo West', ['family'], '', ctx)!.person
	noel := store.person('Noel', ['family'], 'viewer', ctx)!.person
	stranger := store.person('Stranger', ['club'], 'editor', ctx)!.person
	key := group_header(host, ann)!
	member := group_header(host, leo)!
	g := group_id(store, 'family', 'Kids')!
	other := group_id(store, 'club', 'Club')!
	for invalid in [member, '', 'Bearer ' + host.token('worker', ann)!, key + ' '] {
		if _ := store.hold_group(invalid, g, ctx) {
			assert false
		}
	}
	manager := store.hold_group(key, g, ctx)!
	defer { manager.close() }
	first := manager.poll(ctx)!
	assert first.changed && first.state.can_change && first.state.name == 'Kids'
	assert first.state.members.len == 0
	assert !manager.poll(ctx)!.changed
	assert manager.choices('we lé', ctx)! == [PagePerson{leo, 'Léo West'}]
	assert manager.choices('', ctx)!.map(it.name) == ['Ann', 'Ann', 'Léo West', 'Noel']
	assert manager.choices('stran', ctx)!.len == 0
	rev := group_revision(host)!
	if _ := manager.add_member(stranger, ctx) {
		assert false
	}
	if _ := store.remove_group(key, 'club', g, ctx) {
		assert false
	}
	if _ := store.remove_group(key, 'family', other, ctx) {
		assert false
	}
	assert group_revision(host)! == rev
	manager.add_member(leo, ctx)!
	manager.add_member(leo, ctx)!
	assert group_revision(host)! == rev + 1
	assert manager.choices('leo', ctx)!.len == 0
	seen := store.hold_group(member, g, ctx)!
	defer { seen.close() }
	read := seen.poll(ctx)!
	assert !read.state.can_change && read.state.members.len == 1
	assert read.state.members[0] == GroupMember{leo, 'Léo West', '{"kind":"manual"}', true}
	if _ := seen.rename('Rejected', ctx) {
		assert false
	}
	if _ := seen.add_member(noel, ctx) {
		assert false
	}
	if _ := seen.choices('', ctx) {
		assert false
	}
	if _ := seen.remove_member(leo, ctx) {
		assert false
	}
	manager.rename('Children', ctx)!
	renamed := seen.poll(ctx)!
	assert renamed.changed && renamed.state.name == 'Children' && read.state.name == 'Kids'
	store.call('renamePerson', '{"person":"' + leo + '","name":"Leo"}', ctx)!
	assert seen.poll(ctx)!.state.members[0].name == 'Leo'
	group_member_source(store, g, leo, '{"kind":"plugin","plugin":"pi.sign-in","name":"radius"}')!
	group_member_source(store, g, leo, '{"kind":"thing","thing":"board"}')!
	sheet := manager.poll(ctx)!.state.sheet({
		'family': 'Family'
	}, {})!
	assert sheet.manager == 'Managed by Family'
	assert sheet.rows == [GroupLine{leo, 'Leo', 'Added by hand · From radius · Through a share', true, true}]
	assert !seen.poll(ctx)!.state.sheet({}, {})!.rows[0].can_remove
	manager.remove_member(leo, ctx)!
	retained := manager.poll(ctx)!
	assert retained.state.members.len == 2 && retained.state.members.all(!it.removable)
	assert !retained.state.sheet({}, {})!.rows[0].can_remove
	group_role(store, 'family', 'person', noel, '')!
	if _ := manager.add_member(noel, ctx) {
		assert false
	}
	group_role(store, 'family', 'group', g, 'editor')!
	group_role(store, 'family', 'person', ann, 'viewer')!
	assert !manager.poll(ctx)!.state.can_change
	if _ := manager.remove_member(leo, ctx) {
		assert false
	}
	group_role(store, 'family', 'group', g, '')!
	if _ := manager.poll(ctx) {
		assert false
	}
	group_role(store, 'family', 'person', ann, 'admin')!
	if _ := manager.poll(ctx) {
		assert false
	}
	fresh := store.hold_group(key, g, ctx)!
	assert fresh.poll(ctx)!.state.can_change
	fresh.close()
	fresh.close()
	if _ := fresh.choices('', ctx) {
		assert false
	}
	if _ := fresh.rename('Closed', ctx) {
		assert false
	}
	ops := store.hold_group(owner, g, ctx)!
	assert ops.choices('stran', ctx)! == [PagePerson{stranger, 'Stranger'}]
	ops.close()
	println('Group view | admission, picker visibility, source preservation, revocation and reacquisition passed')
}

fn test_group_commit_rechecks_both_picker_parties_and_manager() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	store := host.things_store(ctx)!
	ann := store.person('Ann', ['family'], 'admin', ctx)!.person
	leo := store.person('Leo', ['club'], 'editor', ctx)!.person
	reader := store.person('Reader', ['family'], 'viewer', ctx)!.person
	key := group_header(host, ann)!
	g := group_id(store, 'family', 'Editors')!
	held := store.hold_group(key, g, ctx)!
	defer { held.close() }
	base := '{"workspace":"notes","party":' + encode(directory_party(leo))
	store.call('elevate', base + ',"by":{"kind":"manual"},"until":200}', ctx)!
	assert held.choices('leo', ctx)!.len == 1
	rev := group_revision(host)!
	clock.now = 199
	clock.step = 1
	if _ := held.add_member(leo, ctx) {
		assert false
	}
	clock.step = 0
	assert clock.now == 201 && group_revision(host)! == rev
	assert held.choices('leo', ctx)!.len == 0
	assert held.poll(ctx)!.state.members.len == 0
	store.call('takeBack', base + '}', ctx)!
	mut cancel_base := context.background()
	cancelled, cancel := context.with_cancel(mut cancel_base)
	cancel()
	if _ := held.poll(cancelled) {
		assert false
	}
	if _ := held.add_member(reader, cancelled) {
		assert false
	}
	held.add_member(reader, ctx)!
	assert held.poll(ctx)!.state.members.len == 1
	before_rollback := group_revision(host)!
	clock.step = -1
	if _ := held.rename('Backwards', ctx) {
		assert false
	}
	clock.step = 0
	assert group_revision(host)! == before_rollback
	group_role(store, 'family', 'group', g, 'viewer')!
	group_role(store, 'family', 'person', ann, 'editor')!
	elevate := '{"workspace":"family","party":' + encode(directory_party(ann))
	store.call('elevate', elevate + ',"by":{"kind":"manual"},"until":300}', ctx)!
	assert held.poll(ctx)!.state.can_change
	clock.now = 299
	clock.step = 1
	if _ := held.remove_member(reader, ctx) {
		assert false
	}
	clock.step = 0
	assert held.poll(ctx)!.state.members.len == 1
	assert !held.poll(ctx)!.state.can_change
	println('Group writes | expired picker visibility, cancellation, clock rollback and late demotion refused')
}

fn test_group_removal_survives_restart_and_answers_its_own_manager() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	ann := t.person('Ann', [], '', ctx)!.person
	leo := t.person('Leo', ['family'], '', ctx)!.person
	key := group_header(host, ann)!
	g := group_id(t, 'family', 'Reviewers')!
	group_member_source(t, g, ann, '{"kind":"manual"}')!
	group_member_source(t, g, leo, '{"kind":"manual"}')!
	group_role(t, 'family', 'group', g, 'admin')!
	group_role(t, 'notes', 'group', g, 'participant')!
	party := '{"kind":"group","group":"' + g + '"}'
	t.call('elevate', '{"workspace":"notes","party":' + party + ',"by":{"kind":"manual"},"until":0}', ctx)!
	h := t.hold_group(key, g, ctx)!
	assert h.poll(ctx)!.state.can_change
	rev := group_revision(host)!
	t.remove_group(key, 'family', g, ctx)!
	assert group_revision(host)! == rev + 1
	if _ := h.poll(ctx) {
		assert false
	}
	assert t.group_access(key, g, ctx)! == 'none'
	assert t.role_at(key, 'family', ctx)!.role == 'none'
	assert t.read('membersOf', '{"group":"' + g + '"}', ctx)!.len == 0
	assert t.read('rolesOf', '{"party":' + party + '}', ctx)!.len == 0
	assert t.read('elevationsOf', '{"party":' + party + '}', ctx)!.len == 0
	assert t.read('persons', '{}', ctx)!.len == 3
	assert t.role_at(group_header(host, leo)!, 'family', ctx)!.role == 'editor'
	only := thing_json(t.call('makeGroup', '{"name":"Staff","managedBy":{"kind":"people"}}', ctx)!)!.str()
	owner := group_header(host, t.owner(ctx)!.person)!
	managed := t.hold_group(owner, only, ctx)!
	managed.add_member(ann, ctx)!
	host.crash()!
	next := host.restart()!
	defer { next.close() or {} }
	r := next.things_store(ctx)!
	if _ := managed.poll(ctx) {
		assert false
	}
	if _ := r.hold_group(owner, only, ctx) {
		assert false
	}
	fresh := group_header(next, r.owner(ctx)!.person)!
	joined := r.hold_group(fresh, only, ctx)!
	assert joined.poll(ctx)!.state.members[0].person == ann
	r.remove_group(fresh, 'club', only, ctx)!
	if _ := joined.poll(ctx) {
		assert false
	}
	assert r.group_access(fresh, g, ctx)! == 'none'
	println('Group deletion | atomic cleanup, self-revocation, restart and unrelated roles passed')
}

struct GroupCases {
	revision string
	traces   []GroupTrace
	sheets   []GroupSheetCase
}

struct GroupSheetCase {
	state  GroupState
	path   map[string]string
	titles map[string]string
	answer GroupSheet
}

struct GroupTrace {
	parents map[string]string
	title   string
	minted  []string
	steps   []GroupStep
	groups  []string
	people  []string
}

struct GroupStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn group_snapshot_wire(state GroupState) !string {
	mut rows := []json2.Any{}
	for row in state.members {
		rows << json2.Any({
			'person':    json2.Any(row.person)
			'name':      row.name
			'source':    thing_json(row.source)!
			'removable': row.removable
		})
	}
	return encode({
		'group':      json2.Any(state.group)
		'name':       state.name
		'managed_by': thing_json(state.managed_by)!
		'can_change': state.can_change
		'members':    rows
	})
}

struct GroupReplay {
	host  Host
	store TestThings
mut:
	links   map[string]string
	handles map[string]HeldGroup
	workers map[string]HeldGroup
	watches map[string]GroupWatch
	prior   map[string]&GroupMember
	work    int
	ids     map[string]string
}

fn (r &GroupReplay) substitute(raw string) string {
	mut result := raw
	for source, target in r.ids { result = result.replace(source, target) }
	return result
}

fn (mut r GroupReplay) execute(method string, raw string, ctx context.Context) !string {
	mut args := thing_args(raw)!
	actor := str_field(args, 'actor')
	worker := str_field(args, 'worker')
	group := str_field(args, 'group')
	handle := field(args, 'ref').str()
	match method {
		'createInvite' {
			answer := thing_args(r.store.call(method, raw, ctx)!)!
			id := str_field(answer, 'invite')
			r.links[id] = str_field(answer, 'link')
			return json2.encode(id)
		}
		'redeemInvite' {
			args['link'] = r.links[str_field(args, 'link')] or { return error('Missing group invitation') }
			return r.store.call(method, encode(args), ctx)!
		}
		'watch', 'signal' {
			if method == 'watch' {
				r.watches[handle] = r.store.watch_group(group_header(r.host, actor)!, group, ctx)!
			}
			watch := r.watches[handle] or { return error('Missing active watch') }
			update := watch.poll(ctx)!
			r.work += update.workspace_reads
			return encode({
				'access':  json2.Any(update.access)
				'changes': update.changes.map(json2.Any(it))
			})
		}
		'budget' {
			limit := field(args, 'limit').int()
			if limit >= 0 {
				println('Group access | ' + r.work.str() + ' distinct workspace reads, limit ' + limit.str())
				assert r.work <= limit
			}
			r.work = 0
		}
		'detach' {
			watch := r.watches[handle] or { return error('Missing watch on release') }
			watch.close()
			watch.close()
			if _ := watch.poll(ctx) { return error('Released watch still resolved') }
			r.watches.delete(handle)
			return r.store.group_watch_count().str()
		}
		'hold' {
			header := if worker != '' {
				'Bearer ' + r.host.token('worker', worker)!
			} else {
				group_header(r.host, actor)!
			}
			held := r.store.hold_group(header, group, ctx)!
			r.handles[handle] = held
			if worker != '' { r.workers[worker + '/' + group] = held }
		}
		'poll' {
			held := r.handles[handle] or { return error('Unknown group session') }
			update := held.poll(ctx)!
			// Compare identities independently of the host's allocation counter.
			prefix := handle + '/'
			mut rebuilt := []string{}
			mut next := map[string]&GroupMember{}
			for row in update.rows {
				key := prefix + row.person + '/' + row.source
				next[key] = row
				if prior := r.prior[key] {
					if voidptr(prior) == voidptr(row) { continue }
				}
				rebuilt << row.name
			}
			assert update.rebuilt == rebuilt.len
			assert rebuilt == field(args, 'rebuilt').as_array().map(it.str())
			for key in r.prior.keys() {
				if key.starts_with(prefix) { r.prior.delete(key) }
			}
			for key, row in next { r.prior[key] = row }
			return group_snapshot_wire(update.state)!
		}
		'sources' {
			mut sources := []string{}
			for data in r.store.read('membersOf', encode({
				'group': json2.Any(group)
			}), ctx)! {
				row := thing_args(data)!
				if str_field(row, 'person') == str_field(args, 'person') {
					sources << str_field(field(row, 'source').as_map(), 'kind')
				}
			}
			sources.sort()
			return json2.encode(sources)
		}
		'addMember', 'removeMember', 'renameGroup', 'removeGroup' {
			if worker != '' {
				held := r.workers[worker + '/' + group] or { return error('Unknown worker') }
				match method {
					'addMember' { held.add_member(str_field(args, 'person'), ctx)! }
					'removeMember' { held.remove_member(str_field(args, 'person'), ctx)! }
					else { return error('Unexpected worker write') }
				}
				return 'null'
			}
			if actor == '' {
				return r.store.request(method, raw, ctx)!
			}
			header := group_header(r.host, actor)!
			args.delete('actor')
			return r.store.people_call(header, method, encode(args), ctx)!
		}
		'machineOwner' {
			person := r.store.owner(ctx)!
			return encode({
				'person': json2.Any(person.person)
				'name':   person.name
			})
		}
		else { return r.store.call(method, raw, ctx)! }
	}
	return 'null'
}

fn replay_group_trace(trace GroupTrace) ! {
	mut sites := trace.parents.keys()
	sites.sort()
	host := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'ann'
			workspaces: sites
			parents:    trace.parents
		})!]
	})!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	mut r := GroupReplay{ host: host, store: t }
	defer {
		for _, h in r.handles { h.close() }
	}
	r.ids[trace.minted[0]] = t.owner(ctx)!.person
	for step in trace.steps {
		raw := r.substitute(step.args)
		before_commit := group_revision(host)!
		if step.refused {
			if _ := r.execute(step.method, raw, ctx) {
				assert false, trace.title + ' expected refusal for ' + step.method
			}
			assert group_revision(host)! == before_commit
			continue
		}
		reply := r.execute(step.method, raw, ctx) or { return error(trace.title + ' / ' + step.method + ' / ' + err.msg()) }
		if step.method in ['createPerson', 'makeGroup', 'createInvite'] {
			id := thing_json(reply)!.str()
			assert directory_id(id) && id !in r.ids.values()
			r.ids[trace.minted[r.ids.len]] = id
		}
		assert r.ids.len == step.minted
		expected := r.substitute(step.answer)
		assert render(thing_json(reply)!, .canonical) == render(thing_json(expected)!, .canonical), trace.title + ' ' + step.method
	}
	assert t.group_watch_count() == 0 && r.watches.len == 0
	assert r.ids.len == trace.minted.len
	assert t.read('persons', '{}', ctx)!.map(str_field(thing_args(it)!, 'person')) == trace.people.map(r.ids[it])
	snap := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
	mut groups := snap.docs.keys().filter(it.starts_with('group/')).map(it.all_after('/'))
	groups.sort()
	assert groups == trace.groups.map(r.ids[it])
	assert !snap.docs.keys().any(it.starts_with('invite/'))
}

fn test_pinned_group_admission_and_changes() ! {
	ref := json2.decode[GroupCases]($embed_file('testdata/pi-group-views.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.traces.len == 23 && ref.sheets.len == 10
	for sample in ref.sheets {
		shown := sample.state.sheet(sample.path, sample.titles)!
		assert shown == sample.answer
	}
	println('Group page | 10 joined member sheets matched')
	mut steps := 0
	mut refusals := 0
	for trace in ref.traces {
		replay_group_trace(trace)!
		steps += trace.steps.len
		refusals += trace.steps.filter(it.refused).len
	}
	assert steps == 508 && refusals == 15
	println('Group object | 23 original tests, 508 steps, 15 expected refusals matched')
}

fn test_group_stale_writes_and_large_roster() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	owner := t.owner(ctx)!.person
	key := group_header(host, owner)!
	group := group_id(t, 'family', 'Writers')!
	d := &PeopleDirectory{ host: host.instance, config: host.instance.plan.plugins[0].people or { return error('No group store') } }
	mut initial := d.load(false)!
	server := Actor{ kind: 'server' }
	by := json2.Any({
		'kind': json2.Any('manual')
	})
	for i in 0 .. 100 {
		id := initial.change('createPerson', {
			'name':   json2.Any('Reader ' + i.str())
			'madeBy': by
		}, server)!
		initial.change('addToGroup', {
			'group':  json2.Any(group)
			'person': id
			'source': by
		}, server)!
	}
	initial.validate()!
	d.publish(initial, ctx)!
	h := t.hold_group(key, group, ctx)!
	defer { h.close() }
	roster := h.poll(ctx)!
	assert roster.state.members.len == 100
	member := roster.state.members[0].person
	mut stale := d.load(false)!
	stale.change('removeMember', {
		'group':  json2.Any(group)
		'person': member
	}, t.people_identity(key)!)!
	h.rename('Writers and editors', ctx)!
	if _ := d.publish(stale, ctx) {
		assert false
	}
	fresh := h.poll(ctx)!
	assert fresh.changed && fresh.state.members.len == 100
	assert fresh.rebuilt == 0
	t.call('renamePerson', encode({
		'person': json2.Any(member)
		'name':   'First reviewer'
	}), ctx)!
	renamed := h.poll(ctx)!
	assert renamed.rebuilt == 1 && renamed.rows[0].name == 'First reviewer'
	assert fresh.rows[0].name != renamed.rows[0].name
	for i in 1 .. 100 {
		assert voidptr(renamed.rows[i]) == voidptr(fresh.rows[i])
	}
	println('Group rows | one rename replaced one of 100 immutable objects')
	assert !h.poll(ctx)!.changed
	assert h.choices('', ctx)! == [PagePerson{owner, 'Ann'}]
	if os.getenv('HASHISH_GROUP_BENCH') != '1' { return }
	mut reads := []i64{}
	mut sheets := []i64{}
	for i in 0 .. 35 {
		mut timer := time.new_stopwatch()
		item := h.poll(ctx)!
		elapsed := timer.elapsed().microseconds()
		assert !item.changed
		timer.restart()
		output := item.state.sheet({}, {})!
		draw := timer.elapsed().microseconds()
		assert output.rows.len == 100 && output.rows.all(it.can_remove && !it.kept)
		if i >= 5 {
			reads << elapsed
			sheets << draw
		}
	}
	println('100 members | poll us ' + reads.str())
	println('100 members | sheet us ' + sheets.str())
}

fn roster_grant(t TestThings, workspace string, group string, role string) ! {
	group_role(t, workspace, 'group', group, role)!
}

fn test_synced_roster_reopens_with_grants_suspended_and_local_members_active() ! {
	mut clock := &MembershipTime{}
	h := group_host(mut clock)!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	scope := RosterScope{'test.rosters', 'test', 'first'}
	syncer := t.connect_roster(scope, ctx)!
	if _ := syncer.verify(ctx) {
		assert false
	}
	people := syncer.sync_people([RosterPerson{'sam', 'Sam', ''}], '', ctx)!
	assert people.len == 1 && people[0].subject == 'sam'
	sam := people[0].person
	key := group_header(h, sam)!
	staff := scope.group_id('staff')!
	assert staff == 'synced-groups/test.rosters/test/first/staff'
	groups := [RosterGroup{'staff', 'Staff', ['sam', 'sam', 'missing']}]
	syncer.sync_groups(groups, ctx)!
	if _ := roster_grant(t, 'pi', staff, 'viewer') {
		assert false
	}
	syncer.verify(ctx)!
	roster_grant(t, 'pi', staff, 'viewer')!
	assert t.role_at(key, 'family', ctx)!.role == 'viewer'
	active := t.hold_group(key, staff, ctx)!
	info := active.poll(ctx)!.state
	assert info.members.len == 1 && !info.members[0].removable && !info.can_change
	assert info.sheet({}, {
		'test.rosters': 'Teams'
	})!.rows[0].sources == 'From Teams'
	local := thing_json(t.call('makeGroup', '{"name":"Local","managedBy":{"kind":"people"}}', ctx)!)!.str()
	group_member_source(t, local, sam, '{"kind":"manual"}')!
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	r := next.things_store(ctx)!
	if _ := active.poll(ctx) {
		assert false
	}
	if _ := syncer.sync_groups(groups, ctx) {
		assert false
	}
	rows := r.read('groupsOf', '{"person":"' + sam + '"}', ctx)!
	assert rows.len == 1 && str_field(thing_args(rows[0])!, 'group') == local
	token := group_header(next, sam)!
	assert r.role_at(token, 'family', ctx)!.role == 'none'
	assert r.read('group', '{"group":"' + staff + '"}', ctx)!.len == 1
	assert r.read('rolesOf', '{"party":{"kind":"group","group":"' + staff + '"}}', ctx)!.len == 1
	roster_grant(r, 'pi', staff, 'editor')!
	if _ := roster_grant(r, 'family', staff, 'viewer') {
		assert false
	}
	roster_grant(r, 'family', staff, 'none')!
	if _ := roster_grant(r, 'family', staff, 'viewer') {
		assert false
	}
	roster_grant(r, 'family', staff, '')!
	fresh := r.connect_roster(scope, ctx)!
	fresh.sync_groups(groups, ctx)!
	fresh.verify(ctx)!
	assert r.role_at(token, 'family', ctx)!.role == 'editor'
	fresh.disconnect(ctx)!
	assert r.role_at(token, 'family', ctx)!.role == 'none'
	if _ := fresh.sync_groups(groups, ctx) {
		assert false
	}
	println('Rosters | restart suspended external memberships and retained local members and saved grants')
}

fn test_scope_identity_retirement_replacement_and_reconnect() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	machine := t.owner(ctx)!.person
	scope := RosterScope{'acme.directory', 'site/one', 'A + B'}
	b := RosterScope{'acme.directory', 'site/one', 'B'}
	c := RosterScope{'acme.directory', 'site/two', 'A + B'}
	assert scope.group_id('ä/字')! == 'synced-groups/acme.directory/site%2Fone/A%20%2B%20B/%C3%A4%2F%E5%AD%97'
	a := t.connect_roster(scope, ctx)!
	other := t.connect_roster(b, ctx)!
	separate := t.connect_roster(c, ctx)!
	incoming := [RosterPerson{'sam', 'Sam', machine}, RosterPerson{'sam', 'Duplicate', ''},
		RosterPerson{'ignore', 'Ignored', ''}]
	first := a.sync_people(incoming, 'ignore', ctx)!
	sam := first[0].person
	assert first.len == 1 && sam != machine && directory_id(sam)
	alias := other.sync_people([RosterPerson{'sam', 'Samuel', ''}], '', ctx)!
	assert alias[0].person == sam
	assert separate.sync_people([RosterPerson{'sam', 'Remote', ''}], '', ctx)![0].person != sam
	assert t.read('person', '{"person":"' + sam + '"}', ctx)![0].contains('Samuel')
	token := group_header(host, sam)!
	party := scope.group_id('review')!
	a.sync_groups([RosterGroup{'review', 'Legal', ['sam']}], ctx)!
	a.verify(ctx)!
	roster_grant(t, 'family', party, 'viewer')!
	assert t.role_at(token, 'family', ctx)!.role == 'viewer'
	before_sync := group_revision(host)!
	if _ := a.sync_groups([RosterGroup{'review', 'New', ['sam']},
		RosterGroup{'review', 'Duplicate', []}], ctx) {
		assert false
	}
	assert group_revision(host)! == before_sync
	renewed := t.connect_roster(scope, ctx)!
	assert t.role_at(token, 'family', ctx)!.role == 'none'
	if _ := a.disconnect(ctx) {
		assert false
	}
	if _ := a.sync_people([], '', ctx) {
		assert false
	}
	if _ := a.sync_groups([], ctx) {
		assert false
	}
	renewed.sync_groups([RosterGroup{'review', 'Renamed', ['sam']}], ctx)!
	renewed.verify(ctx)!
	assert t.role_at(token, 'family', ctx)!.role == 'viewer'
	assert t.hold_group(token, party, ctx)!.poll(ctx)!.state.name == 'Renamed'
	renewed.sync_groups([], ctx)!
	assert t.role_at(token, 'family', ctx)!.role == 'none'
	assert t.read('rolesOf', '{"party":{"kind":"group","group":"' + party + '"}}', ctx)!.len == 0
	renewed.sync_people([], '', ctx)!
	assert t.read('person', '{"person":"' + sam + '"}', ctx)!.len == 1
	other.sync_people([], 'sam', ctx)!
	assert host.authenticate(token) != none
	other.sync_people([], '', ctx)!
	assert host.authenticate(token) == none
	assert t.read('person', '{"person":"' + sam + '"}', ctx)!.len == 0
	assert t.owner(ctx)!.person == machine
	println('Rosters | provider boundaries, stale registration, atomic sync, rename and last-scope retirement passed')
}

fn test_roster_cannot_take_over_a_locally_managed_person() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	ann := t.person('Ann', ['family'], 'editor', ctx)!.person
	key := group_header(host, ann)!
	source := RosterScope{'test.rosters', 'test', 'project'}
	r := t.connect_roster(source, ctx)!
	rows := r.sync_people([RosterPerson{'ann', 'Imported name', ann}], '', ctx)!
	assert rows[0].person == ann
	r.sync_people([], '', ctx)!
	assert t.read('person', '{"person":"' + ann + '"}', ctx)![0].contains('"name":"Ann"')
	assert t.role_at(key, 'family', ctx)!.role == 'editor'
	if _ := t.set_source_groups(ann, '{"kind":"plugin","plugin":"pi.things","name":"synced-groups/test.rosters/test/project"}', ['Spoofed'], ctx) {
		assert false
	}
	if _ := t.connect_roster(RosterScope{'bad/path', 'test', 'project'}, ctx) {
		assert false
	}
	if _ := r.sync_groups([RosterGroup{'', 'Invalid', []}], ctx) {
		assert false
	}
}

struct RosterReference {
	revision   string
	results    []RosterTrace
	identities []RosterIdentity
}

struct RosterIdentity {
	source RosterScope
	name   string
}

struct RosterTrace {
	title  string
	picker []string
	grants []RosterTransition
}

struct RosterTransition {
	workspace string
	role      string
	refused   bool
}

fn test_roster_visibility_and_grants_match_pi() ! {
	ref := json2.decode[RosterReference]($embed_file('testdata/pi-roster-sync.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && ref.results.len == 3
	for expected in ref.identities {
		assert expected.source.key()! == expected.name
	}
	mut clock := &MembershipTime{}
	h := group_host(mut clock)!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	key := group_header(h, t.owner(ctx)!.person)!
	viewer := t.person('Reader', ['family'], 'viewer', ctx)!.person
	if _ := t.share_groups(group_header(h, viewer)!, 'family', ctx) {
		assert false
	}
	root := RosterScope{'test.rosters', 'test', 'first'}
	second := RosterScope{'test.rosters', 'test', 'second'}
	first := t.connect_roster(root, ctx)!
	items := [RosterGroup{'admins', 'Admins', []}]
	first.sync_groups(items, ctx)!
	mut picks := []string{}
	picks << json2.encode(t.share_groups(key, 'family', ctx)!)
	first.verify(ctx)!
	picks << json2.encode(t.share_groups(key, 'family', ctx)!)
	party := root.group_id('admins')!
	grants := ref.results[2].grants
	assert grants.len == 6 && !grants[0].refused
	roster_grant(t, grants[0].workspace, party, grants[0].role)!
	first.disconnect(ctx)!
	next := t.connect_roster(second, ctx)!
	next.sync_groups(items, ctx)!
	picks << json2.encode(t.share_groups(key, 'family', ctx)!)
	for step in grants[1..] {
		before_commit := group_revision(h)!
		if step.refused {
			if _ := roster_grant(t, step.workspace, party, step.role) {
				assert false
			}
			assert group_revision(h)! == before_commit
		} else {
			roster_grant(t, step.workspace, party, step.role)!
		}
	}
	next.verify(ctx)!
	picks << json2.encode(t.share_groups(key, 'family', ctx)!)
	assert picks.len == ref.results[1].picker.len && picks.len == 4
	for i, raw in picks {
		assert render(thing_json(raw)!, .canonical) == render(thing_json(ref.results[1].picker[i])!, .canonical)
	}
	assert t.read('group', '{"group":"' + party + '"}', ctx)!.len == 1
	assert t.read('group', '{"group":"' + second.group_id('admins')! + '"}', ctx)!.len == 1
	assert t.read('rolesAt', '{"at":"pi"}', ctx)!.len == 1
	assert t.share_groups(key, 'family', ctx)![0].group == second.group_id('admins')!
	println('Rosters | 4 original picker states, 6 grant decisions and 3 encoded scope names matched')
}

fn test_group_watch_delivers_committed_transitions_and_releases_every_cursor() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	ann := t.person('Ann', ['family'], 'viewer', ctx)!.person
	key := group_header(host, ann)!
	g := group_id(t, 'family', 'Ops')!
	group_role(t, 'family', 'group', g, 'editor')!
	mut base := context.background()
	cancelled, cancel := context.with_cancel(mut base)
	cancel()
	if _ := t.watch_group(key, g, cancelled) {
		assert false
	}
	if _ := t.watch_group(key, 'invalid', ctx) {
		assert false
	}
	if _ := t.watch_group(key + ' ', g, ctx) {
		assert false
	}
	assert t.group_watch_count() == 0
	first := t.watch_group(key, g, ctx)!
	second := t.watch_group(key, g, ctx)!
	assert t.group_watch_count() == 2 && first.poll(ctx)!.access == 'see'
	group_role(t, 'family', 'person', ann, 'none')!
	group_role(t, 'family', 'person', ann, 'admin')!
	if _ := first.poll(cancelled) {
		assert false
	}
	assert first.poll(ctx)!.changes == ['none', 'change']
	assert first.poll(ctx)!.changes.len == 0
	first.close()
	assert second.poll(ctx)!.changes == ['none', 'change']
	assert t.group_watch_count() == 1
	before := group_revision(host)!
	if _ := t.remove_group(key, 'club', g, ctx) {
		assert false
	}
	assert group_revision(host)! == before
	assert second.poll(ctx)!.workspace_reads == 0
	group_role(t, 'family', 'person', ann, 'viewer')!
	t.call('elevate', '{"workspace":"family","party":' + encode(directory_party(ann)) + ',"by":{"kind":"manual"},"until":200}', ctx)!
	assert second.poll(ctx)!.changes == ['see', 'change']
	clock.now = 200
	expired := second.poll(ctx)!
	assert expired.access == 'see' && expired.changes == ['see']
	host.crash()!
	assert t.group_watch_count() == 0
	if _ := second.poll(ctx) {
		assert false
	}
	second.close()
	next := host.restart()!
	defer { next.close() or {} }
	reopened := next.things_store(ctx)!
	if _ := reopened.watch_group(key, g, ctx) {
		assert false
	}
	fresh := reopened.watch_group(group_header(next, ann)!, g, ctx)!
	defer { fresh.close() }
	assert fresh.poll(ctx)!.access == 'see'
	println('Group watches | two independent cursors, cancelled reads, expiry, failed writes and restart passed')
}

fn test_group_worker_requires_live_session_and_current_manager_access() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	id := group_id(t, 'family', 'Editors')!
	viewer := t.person('Viewer', ['family'], 'viewer', ctx)!.person
	key := 'Bearer ' + host.token('worker', 'family')!
	other := 'Bearer ' + host.token('worker', 'club')!
	for header in [key, other, 'Bearer ' + host.token('worker', 'pi')!,
		'Bearer ' + host.token('worker', t.owner(ctx)!.person)!] {
		if _ := t.hold_group(header, id, ctx) {
			assert false
		}
	}
	party := '{"workspace":"family","party":{"kind":"agent","session":"family"}'
	t.call('setRole', party + ',"role":"admin","by":{"kind":"manual"},"source":{"kind":"manual"}}', ctx)!
	held := t.hold_group(key, id, ctx)!
	defer { held.close() }
	assert held.poll(ctx)!.state.can_change
	if _ := t.hold_group(other, id, ctx) {
		assert false
	}
	worker_watch := t.watch_group(key, id, ctx)!
	defer { worker_watch.close() }
	assert worker_watch.poll(ctx)!.access == 'change'
	if _ := t.remove_group(key, 'family', id, ctx) {
		assert false
	}
	people := thing_json(t.call('makeGroup', '{"name":"People","managedBy":{"kind":"people"}}', ctx)!)!.str()
	assert t.group_access(key, people, ctx)! == 'none'
	t.call('unsetRole', party + '}', ctx)!
	assert worker_watch.poll(ctx)!.changes == ['none']
	rev := group_revision(host)!
	if _ := held.add_member(viewer, ctx) {
		assert false
	}
	if _ := held.poll(ctx) {
		assert false
	}
	assert held.session.cache.len == 0 && held.session.closed
	assert group_revision(host)! == rev
	println('Worker management | wrong session, owner collision, people-only actions and withdrawn Admin refused')
}

fn test_group_watch_overflow_ends_only_the_slow_observer() ! {
	mut clock := &MembershipTime{}
	host := group_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	ann := t.person('Ann', ['family'], 'viewer', ctx)!.person
	key := group_header(host, ann)!
	g := group_id(t, 'family', 'QA')!
	slow := t.watch_group(key, g, ctx)!
	fast := t.watch_group(key, g, ctx)!
	defer { fast.close() }
	for i in 0 .. 129 {
		if i == 128 {
			assert t.group_watch_count() == 2
		}
		group_role(t, 'family', 'person', ann, if i % 2 == 0 { 'admin' } else { 'viewer' })!
		assert fast.poll(ctx)!.changes == [if i % 2 == 0 { 'change' } else { 'none' }]
	}
	assert t.group_watch_count() == 1
	if _ := slow.poll(ctx) {
		assert false
	}
	assert fast.poll(ctx)!.access == 'change'
	assert t.group_access(key, g, ctx)! == 'change'
	println('Group watches | a slow observer ends on transition 129 without discarding the committed write')
}
