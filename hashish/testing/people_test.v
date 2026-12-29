module testing

import context
import hashish.internal.chord
import hashish.internal.model { digest, encode, field, render, str_field }
import json2
import os
import rand
import time

fn directory_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{ user: 'ann', workspaces: ['family', 'studio'] })!]
	})!
}

fn directory_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn roles_of_person(t TestThings, person string) ![]string {
	return t.read('rolesOf', encode({
		'party': directory_party(person)
	}), context.background())!
}

fn test_owner_flag_changes_with_root_role_and_live_authority() ! {
	host := directory_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	owner := t.owner(ctx)!
	assert owner.name == 'Ann' && directory_id(owner.person)
	assert t.read('persons', '{}', ctx)!.len == 1
	ann := 'Bearer ' + host.token('person', owner.person)!
	leo := t.person('Leo', ['family'], '', ctx)!
	kim := t.person('Kim', [], '', ctx)!
	leo_key := 'Bearer ' + host.token('person', leo.person)!
	worker := 'Bearer ' + host.token('worker', owner.person)!
	row := ShareRow{ party: encode(directory_party(leo.person)) }
	assert t.share(ann, row, ShareChoice{ kind: 'rung', role: 'viewer' }, ctx)! == 'null'
	initial := directory_snapshot(host)!
	assert roles_of_person(t, leo.person)!.len == 2
	t.set_owner(ann, leo.person, false, ctx)!
	for header in [leo_key, worker, '', ann + ' '] {
		if _ := t.set_owner(header, kim.person, true, ctx) {
			assert false
		}
	}
	if _ := t.set_owner(ann, owner.person, false, ctx) {
		assert false
	}
	if _ := t.set_owner(ann, 'unknown', true, ctx) {
		assert false
	}
	assert directory_snapshot(host)!.revision == initial.revision
	t.set_owner(ann, leo.person, true, ctx)!
	promoted := directory_snapshot(host)!
	assert promoted.revision == initial.revision + 1
	assert t.read('person', '{"person":"' + leo.person + '"}', ctx)![0].contains('"owner":true')
	roles := roles_of_person(t, leo.person)!
	assert roles.len == 2 && roles[0].contains('"role":"editor"') && roles[1].contains('"as":"owner"')
	t.set_owner(ann, leo.person, true, ctx)!
	if _ := t.share(ann, row, ShareChoice{ kind: 'inherit' }, ctx) {
		assert false
	}
	assert directory_snapshot(host)!.revision == promoted.revision
	t.set_owner(leo_key, kim.person, true, ctx)!
	t.set_owner(ann, kim.person, false, ctx)!
	t.set_owner(ann, leo.person, false, ctx)!
	if _ := t.set_owner(leo_key, kim.person, true, ctx) {
		assert false
	}
	if _ := t.share(leo_key, row, ShareChoice{ kind: 'remove' }, ctx) {
		assert false
	}
	assert roles_of_person(t, leo.person)! == [roles[0]]
	assert roles_of_person(t, kim.person)!.len == 0
	assert t.call('renamePerson', '{"person":"' + owner.person + '","name":"Renamed"}', ctx)! == 'null'
	host.crash()!
	if _ := t.owner(ctx) {
		assert false
	}
	next := host.restart()!
	defer { next.close() or {} }
	reopened := next.things_store(ctx)!
	assert reopened.owner(ctx)! == PagePerson{owner.person, 'Renamed'}
	assert reopened.read('persons', '{}', ctx)!.len == 3
	assert roles_of_person(reopened, leo.person)! == [roles[0]]
	if _ := reopened.set_owner(ann, leo.person, true, ctx) {
		assert false
	}
	assert next.authenticate(ann) == none
	println('Owner and root role survived a crash. Prior sign-ins, a worker and a former owner were refused.')
}

fn test_people_source_ownership_and_atomic_replacement() ! {
	host := directory_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	ada := t.person('Ada', [], '', ctx)!.person
	cy := t.person('Cy', [], '', ctx)!.person
	source := '{"kind":"plugin","plugin":"pi.sign-in","name":"radius"}'
	other := '{"kind":"plugin","plugin":"pi.sign-in","name":"radius/two"}'
	t.set_source_groups(ada, source, ['Staff', 'Admins', 'Staff'], ctx)!
	t.set_source_groups(cy, source, ['Staff'], ctx)!
	t.set_source_groups(ada, other, ['Staff'], ctx)!
	mut rows := t.read('groupsOf', '{"person":"' + ada + '"}', ctx)!
	assert rows.len == 3
	staff := str_field(thing_args(rows[0])!, 'group')
	query := '{"group":"' + staff + '"}'
	member := '{"group":"' + staff + '","person":"' + ada + '","source":{"kind":"manual"}}'
	assert t.call('addToGroup', member, ctx)! == 'null'
	before := directory_snapshot(host)!
	assert t.call('addToGroup', member, ctx)! == 'null'
	if _ := t.set_source_groups(ada, source, ['Uncommitted', ''], ctx) {
		assert false
	}
	if _ := t.set_source_groups(ada, '{"kind":"manual"}', [], ctx) {
		assert false
	}
	assert directory_snapshot(host)!.revision == before.revision
	assert t.read('membersOf', query, ctx)!.len == 3
	t.remove_member(staff, ada, ctx)!
	assert t.read('membersOf', query, ctx)!.len == 2
	t.set_source_groups(ada, source, [], ctx)!
	rows = t.read('groupsOf', '{"person":"' + ada + '"}', ctx)!
	assert rows.len == 1 && rows[0].contains('radius/two')
	named := t.read('membersOf', query, ctx)!
	assert named.len == 1 && named[0].contains('"name":"Cy"') && named[0].contains('"removable":false')
	t.set_source_groups(ada, source, ['Staff', 'Admins'], ctx)!
	assert t.read('membersOf', query, ctx)!.len == 2
}

fn test_people_reject_invalid_authority_and_damaged_directory() ! {
	host := directory_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	if _ := t.person('Partial', ['family', 'missing', 'studio'], '', ctx) {
		assert false
	}
	people := t.read('persons', '{}', ctx)!
	assert people.len == 2
	person := str_field(thing_args(people[1])!, 'person')
	assert roles_of_person(t, person)!.len == 1
	plugin_id := thing_json(t.call('createPerson', '{"name":"Managed","madeBy":{"kind":"plugin","plugin":"pi.things","name":"enrollment/test"}}', ctx)!)!.str()
	if _ := t.call('setOwner', '{"person":"' + plugin_id + '","owner":true}', ctx) {
		assert false
	}
	if _ := t.call('setOwner', '{"person":"' + person + '","owner":true,"caller":{"kind":"server"}}', ctx) {
		assert false
	}
	if _ := t.call('createPerson', '{"name":"New","name":"Dup","madeBy":{"kind":"manual"}}', ctx) {
		assert false
	}
	group := thing_json(t.call('makeWorkspaceGroup', '{"workspace":"family","name":"Writing"}', ctx)!)!.str()
	ann := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	if _ := t.share(ann, ShareRow{ party: '{"kind":"group","group":"' + group + '"}' },
		ShareChoice{ kind: 'rung', role: 'viewer' }, ctx) {
		assert false
	}
	mut bg := context.background()
	cancelled, cancel := context.with_cancel(mut bg)
	cancel()
	if _ := t.person('Cancelled', [], '', cancelled) {
		assert false
	}
	assert t.read('persons', '{}', ctx)!.len == 3
	snap := directory_snapshot(host)!
	machine := str_field(field(snap.docs, 'machine').as_map(), 'person')
	chord.commit(host.runtime.dirs.state, record_scope, directory_object, snap.revision, rand.uuid_v4(),
		digest(json2.Any('damage')), map[string]json2.Any{}, [role_key(t.pi, 'person/' + machine)])!
	if _ := t.read('persons', '{}', ctx) {
		assert false
	}
	next := host.restart()!
	defer { next.close() or {} }
	if _ := next.things_store(ctx) {
		assert false
	}
}

struct PeopleReference {
	revision string
	cases    []PeopleTrace
}

struct PeopleTrace {
	title  string
	minted []string
	steps  []PeopleStep
	reads  []PeopleRead
}

struct PeopleStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

struct PeopleRead {
	name     string
	keys     string
	expected []string
}

fn actual_ids(text string, placeholders []string, generated []string) string {
	mut actual := text
	for index, id in generated { actual = actual.replace(placeholders[index], id) }
	return actual
}

fn created_ids(h Host) ![]string {
	snap := directory_snapshot(h)!
	mut ids := []string{}
	for name, _ in snap.docs {
		if name.starts_with('person/') || name.starts_with('group/') {
			id := name.all_after('/')
			assert directory_id(id)
			ids << id
		}
	}
	ids.sort()
	return ids
}

fn replay_people(trace PeopleTrace) ! {
	ctx := context.background()
	mut host := directory_host()!
	defer { host.close() or {} }
	mut t := host.things_store(ctx)!
	mut ids := created_ids(host)!
	for step in trace.steps {
		raw := actual_ids(step.args, trace.minted, ids)
		previous := directory_snapshot(host)!
		if step.refused {
			if _ := t.call(step.method, raw, ctx) {
				assert false, trace.title
			}
			assert directory_snapshot(host)!.revision == previous.revision
			continue
		}
		answer := match step.method {
			'restart' {
				host = host.restart()!
				t = host.things_store(ctx)!
				'null'
			}
			'machineOwner' {
				owner := t.owner(ctx)!
				encode({
					'person': json2.Any(owner.person)
					'name':   owner.name
				})
			}
			'setSourceGroups' {
				row := thing_args(raw)!
				t.set_source_groups(str_field(row, 'person'), encode(field(row, 'source')),
					field(row, 'groups').as_array().map(it.str()), ctx)!
				'null'
			}
			'removeMember' {
				row := thing_args(raw)!
				t.remove_member(str_field(row, 'group'), str_field(row, 'person'), ctx)!
				'null'
			}
			else { t.call(step.method, raw, ctx)! }
		}
		after := created_ids(host)!
		assert after.len == step.minted && after.len >= ids.len, trace.title
		assert after[..ids.len] == ids, trace.title
		ids = after.clone()
		expected := actual_ids(step.answer, trace.minted, ids)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), trace.title
	}
	assert ids.len == trace.minted.len
	for query in trace.reads {
		keys := actual_ids(query.keys, trace.minted, ids)
		rows := t.read(query.name, keys, ctx)!
		assert rows.len == query.expected.len, trace.title
		for n, row in rows {
			expected := actual_ids(query.expected[n], trace.minted, ids)
			assert render(thing_json(row)!, .canonical) == render(thing_json(expected)!, .canonical), trace.title
		}
	}
}

fn test_pinned_people_writes_groups_and_ownership() ! {
	data := json2.decode[PeopleReference]($embed_file('testdata/pi-people.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.len == 7
	mut steps := 0
	mut queries := 0
	for trace in data.cases {
		replay_people(trace)!
		steps += trace.steps.len
		queries += trace.reads.len
	}
	assert steps == 46 && queries == 67
	println('People | 7 pinned scenarios, 46 steps and 67 ordered reads matched')
}

fn test_people_pagination_conflicts_and_private_storage() ! {
	host := directory_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	d := &PeopleDirectory{ host: host.instance, config: PeopleConfig{ workspaces: [
		'family',
		'studio',
	] } }
	mut view := d.load(false)!
	for i in 0 .. 100 {
		view.change('createPerson', {
			'name':   json2.Any('Reviewer ' + i.str())
			'madeBy': {
				'kind': json2.Any('manual')
			}
		}, Actor{ kind: 'server' })!
	}
	view.validate()!
	d.publish(view, ctx)!
	assert t.read('persons', '{}', ctx)!.len == 101
	first := thing_args(t.service.invoke(ThingRequest{ method: 'persons.all', limit: 100 }, ctx)!)!
	assert field(first, 'items').as_array().len == 100
	cursor := str_field(first, 'next')
	assert cursor != ''
	mut stale := d.load(false)!
	machine := t.owner(ctx)!
	stale.change('renamePerson', {
		'person': json2.Any(machine.person)
		'name':   'Stale'
	}, Actor{ kind: 'server' })!
	t.person('New arrival', [], '', ctx)!
	if _ := d.publish(stale, ctx) {
		assert false
	}
	assert t.owner(ctx)! == machine
	if _ := t.service.invoke(ThingRequest{ method: 'persons.all', limit: 100, after: cursor }, ctx) {
		assert false
	}
	assert t.read('persons', '{}', ctx)!.len == 102
	other := directory_host()!
	defer { other.close() or {} }
	assert other.things_store(ctx)!.read('persons', '{}', ctx)!.len == 1
	if os.getenv('HASHISH_PEOPLE_BENCH') == '1' {
		measure_people(t, machine, ctx)!
	}
}

fn measure_people(t TestThings, owner PagePerson, ctx context.Context) ! {
	mut reads := []i64{}
	mut writes := []i64{}
	for i in 0 .. 35 {
		mut timer := time.new_stopwatch()
		assert t.read('persons', '{}', ctx)!.len == 102
		read := timer.elapsed().microseconds()
		timer.restart()
		assert t.call('renamePerson', encode({
			'person': json2.Any(owner.person)
			'name':   'Test owner ' + i.str()
		}), ctx)! == 'null'
		write := timer.elapsed().microseconds()
		if i >= 5 {
			reads << read
			writes << write
		}
	}
	println('102 people | read us ' + reads.str())
	println('102 people | rename us ' + writes.str())
}

@[heap]
struct PeopleClock {
mut:
	now  i64 = 100
	step i64
}

fn test_permissions_change_at_commit_and_survive_restart() ! {
	mut clock := &PeopleClock{}
	mut parents := {
		'notes': 'family'
	}
	plugin := people_plugin(PeopleConfig{
		user:       'ann'
		workspaces: ['family', 'notes', 'studio']
		parents:    parents
		now:        fn [mut clock] () i64 {
			n := clock.now
			clock.now += clock.step
			return n
		}
	})!
	parents['notes'] = 'studio'
	host := test_server(Options{ plugins: [plugin] })!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	ann := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	bea := t.person('Bea', ['family'], 'viewer', ctx)!.person
	key := 'Bearer ' + host.token('person', bea)!
	worker := 'Bearer ' + host.token('worker', bea)!
	missing := 'Bearer ' + host.token('person', 'missing')!
	id := thing_json(t.call('makeWorkspaceGroup', '{"workspace":"family","name":"Authors"}', ctx)!)!.str()
	private_group := thing_json(t.call('makeWorkspaceGroup', '{"workspace":"notes","name":"Design"}', ctx)!)!.str()
	person := encode(directory_party(bea))
	group := '{"kind":"group","group":"' + id + '"}'
	role := ',"role":"editor","source":{"kind":"manual"},"by":{"kind":"manual"}}'
	assert t.role_at(key, 'notes', ctx)!.role == 'viewer'
	assert t.role_at(key, 'studio', ctx)!.role == 'none'
	assert t.group_access(ann, id, ctx)! == 'change'
	assert t.group_access(key, id, ctx)! == 'none'
	assert t.group_access(ann, 'missing', ctx)! == 'none'
	for rejected in [missing, worker, ''] {
		if _ := t.role_at(rejected, 'family', ctx) {
			assert false
		}
		if _ := t.rename_group(rejected, id, 'Spoofed', ctx) {
			assert false
		}
	}
	if _ := t.role_at(ann, 'unknown', ctx) {
		assert false
	}
	if _ := t.call('setRole', '{"workspace":"studio","party":' + group + role, ctx) {
		assert false
	}
	t.call('setRole', '{"workspace":"notes","party":' + group + role, ctx)!
	assert t.group_access(key, id, ctx)! == 'see'
	t.call('setPrivate', '{"workspace":"notes","private":true}', ctx)!
	assert t.group_access(key, id, ctx)! == 'none'
	assert t.role_at(key, 'notes', ctx)!.role == 'none'
	t.call('addToGroup', '{"group":"' + id + '","person":"' + bea + '","source":{"kind":"manual"}}', ctx)!
	resolved := t.role_at(key, 'notes', ctx)!
	assert resolved.role == 'editor' && resolved.at == 'notes' && resolved.party == 'group/' + id
	assert t.group_access(key, id, ctx)! == 'see'
	if _ := t.rename_group(key, id, 'Denied', ctx) {
		assert false
	}
	t.call('setRole', '{"workspace":"notes","party":' + person + role.replace('editor', 'none'), ctx)!
	assert t.role_at(key, 'notes', ctx)!.role == 'none'
	base := '{"workspace":"family","party":' + group
	grant := base + ',"by":{"kind":"manual"},"until":'
	for invalid in ['100', '-1', 'null', '"200"', '9007199254740992'] {
		if _ := t.call('elevate', grant + invalid + '}', ctx) {
			assert false
		}
	}
	t.call('elevate', grant + '200,"request":"approved"}', ctx)!
	assert t.group_access(key, private_group, ctx)! == 'change'
	elevations := t.read('elevationsOf', '{"party":' + group + '}', ctx)!
	assert elevations.len == 1 && elevations[0].contains('"grantedAt":100')
	assert t.read('elevationsAt', '{"at":"family"}', ctx)! == elevations
	t.rename_group(key, private_group, 'Design review', ctx)!
	checked := directory_snapshot(host)!
	clock.now = 199
	clock.step = 1
	if _ := t.rename_group(key, private_group, 'Expired at commit', ctx) {
		assert false
	}
	clock.step = 0
	assert clock.now == 201
	assert directory_snapshot(host)!.revision == checked.revision
	assert t.role_at(key, 'notes', ctx)!.role == 'none'
	assert t.group_access(key, private_group, ctx)! == 'none'
	assert t.read('group', '{"group":"' + private_group + '"}', ctx)![0].contains('Design review')
	t.call('elevate', grant + '0}', ctx)!
	assert t.role_at(key, 'notes', ctx)!.role == 'admin'
	host.crash()!
	next := host.restart()!
	defer { next.close() or {} }
	r := next.things_store(ctx)!
	if _ := r.role_at(key, 'notes', ctx) {
		assert false
	}
	token := 'Bearer ' + next.token('person', bea)!
	assert r.role_at(token, 'notes', ctx)!.role == 'admin'
	r.call('takeBack', base + '}', ctx)!
	assert r.read('elevationsOf', '{"party":' + group + '}', ctx)!.len == 0
	assert r.role_at(token, 'notes', ctx)!.role == 'none'
	r.call('unsetRole', '{"workspace":"notes","party":' + person + '}', ctx)!
	assert r.role_at(token, 'notes', ctx)!.role == 'editor'
	r.remove_member(id, bea, ctx)!
	assert r.role_at(token, 'notes', ctx)!.role == 'none'
	if _ := r.rename_group(token, private_group, 'Revoked', ctx) {
		assert false
	}
	println('Private roles, shared visibility, expiry at commit, restart and revocation passed.')
}

fn test_people_rejects_invalid_trees_and_provider_edits() ! {
	wall := time.now().unix_milli()
	current := PeopleConfig{}.clock()!
	assert current >= wall && current <= time.now().unix_milli()
	for edges in [{
		'a': 'b'
		'b': 'a'
	}, {
		'a': 'a'
	}, {
		'pi': 'a'
	}, {
		'a': 'absent'
	}, {
		'absent': 'pi'
	}] {
		if _ := people_plugin(PeopleConfig{ workspaces: ['a', 'b'], parents: edges }) {
			assert false
		}
	}
	host := directory_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	id := t.owner(ctx)!.person
	ann := 'Bearer ' + host.token('person', id)!
	source := '{"kind":"plugin","plugin":"pi.sign-in","name":"Directory"}'
	t.set_source_groups(id, source, ['Support'], ctx)!
	groups := t.read('groupsOf', '{"person":"' + id + '"}', ctx)!
	group := str_field(thing_args(groups[0])!, 'group')
	assert t.group_access(ann, group, ctx)! == 'see'
	if _ := t.rename_group(ann, group, 'Spoofed', ctx) {
		assert false
	}
	// Use a real deadline above 2^32 as well as the deterministic clock.
	staff := t.person('Reviewer', ['studio'], 'viewer', ctx)!.person
	token := 'Bearer ' + host.token('person', staff)!
	until := time.now().unix_milli() + 60000
	base := '{"workspace":"studio","party":' + encode(directory_party(staff))
	t.call('elevate', base + ',"by":{"kind":"manual"},"until":' + until.str() + '}', ctx)!
	assert t.role_at(token, 'studio', ctx)!.role == 'admin'
	assert t.role_at(token, 'family', ctx)!.role == 'none'
	t.call('takeBack', base + '}', ctx)!
	assert t.role_at(token, 'studio', ctx)!.role == 'viewer'
}
