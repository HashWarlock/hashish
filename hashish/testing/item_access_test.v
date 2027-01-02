module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, str_field }
import json2
import os
import time

fn item_fixture() !Host {
	config := PeopleConfig{
		user:       'Ann'
		workspaces: ['billing', 'desk', 'review', 'sibling', 'other']
		parents:    {
			'desk':    'billing'
			'review':  'desk'
			'sibling': 'billing'
		}
		now:        fn () i64 { return 100 }
	}
	return test_server(Options{ plugins: [people_plugin(config)!] })!
}

fn item_version(h Host) !int {
	return chord.read(h.instance.tree.dirs.state, record_scope, directory_object)!.revision
}

fn board(t TestThings, place string) !string {
	raw := t.call('make', encode({
		'kind':      json2.Any('test.board')
		'name':      'Plan'
		'workspace': place
		'input':     json2.Any(map[string]json2.Any{})
		'by':        json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'test.author'
		})
	}), context.background())!
	return json2.decode[string](raw)!
}

fn archive_place(t TestThings, parent string, at string, hidden bool) ! {
	raw := t.call('setArchived', encode({
		'workspace': json2.Any(at)
		'parent':    parent
		'archived':  hidden
	}), context.background())!
	assert field(thing_args(raw)!, 'archived') == json2.Any(hidden)
}

fn test_item_placement_access_and_recovery() ! {
	host := item_fixture()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	owner := t.owner(ctx)!.person
	admin := 'Bearer ' + host.token('person', owner)!
	id := board(t, 'billing')!
	lookup := '{"thing":"' + id + '"}'
	assert t.read('thing', lookup, ctx)!.len == 1
	assert t.read('placesIn', '{"workspace":"billing"}', ctx)!.len == 1
	assert t.read('madeBy', '{"kind":"test.board","by":{"kind":"plugin","plugin":"test.author"}}', ctx)!.len == 1
	kim := t.person('Kim', ['other'], 'editor', ctx)!.person
	user := 'Bearer ' + host.token('person', kim)!
	lee := t.person('Lee', ['desk'], 'admin', ctx)!.person
	lower := 'Bearer ' + host.token('person', lee)!
	assert t.role_on(lower, 'desk', id, ctx)!.role == 'participant'
	offer := InviteOffer{ role: 'editor', target: id }
	if _ := t.invite(lower, 'desk', offer, ctx) {
		assert false
	}
	if _ := t.invite(admin, 'other', offer, ctx) {
		assert false
	}
	link := t.invite(admin, 'review', offer, ctx)!.url.all_after('#')
	t.call('setDefaults', '{"workspace":"desk","showsThings":false}', ctx)!
	version := item_version(host)!
	if _ := t.role_on(admin, 'review', id, ctx) {
		assert false
	}
	assert str_field(thing_args(t.join_invite(user, link, ctx)!)!, 'reason') == 'gone'
	assert item_version(host)! == version
	t.call('setSwitch', '{"workspace":"desk","item":{"kind":"thing","thing":"' + id + '"},"shown":true}', ctx)!
	assert t.read('switchesIn', '{"workspace":"desk"}', ctx)!.len == 1
	joined := thing_args(t.join_invite(user, link, ctx)!)!
	assert str_field(joined, 'kind') == 'joined'
	assert str_field(joined, 'workspace') == 'billing'
	assert field(joined, 'path') == json2.Any([json2.Any('pi'), json2.Any('billing')])
	assert str_field(joined, 'thing') == id
	assert t.role_at(user, 'billing', ctx)!.role == 'none'
	assert t.role_on(user, 'billing', id, ctx)!.role == 'editor'
	assert t.role_on(user, 'desk', id, ctx)!.role == 'none'
	t.call('rename', '{"name":"Plan 2","thing":"' + id + '"}', ctx)!
	assert t.read('placeOf', lookup, ctx)![0].contains('Plan 2')
	archive_place(t, 'billing', 'sibling', true)!
	archive_place(t, 'pi', 'billing', true)!
	repeated := item_version(host)!
	archive_place(t, 'pi', 'billing', true)!
	if _ := t.role_at(admin, 'review', ctx) {
		assert false
	}
	if _ := t.role_on(user, 'billing', id, ctx) {
		assert false
	}
	assert t.read('thing', lookup, ctx)!.len == 0
	if _ := archive_place(t, 'desk', 'review', false) {
		assert false
	}
	assert item_version(host)! == repeated
	host.crash()!
	restarted := host.restart()!
	defer { restarted.close() or {} }
	store := restarted.things_store(ctx)!
	key := 'Bearer ' + restarted.token('person', owner)!
	if _ := store.role_at(key, 'billing', ctx) {
		assert false
	}
	archive_place(store, 'pi', 'desk', false)!
	assert store.role_at(key, 'review', ctx)!.role == 'admin'
	if _ := store.role_at(key, 'sibling', ctx) {
		assert false
	}
	reader := 'Bearer ' + restarted.token('person', kim)!
	assert store.role_on(reader, 'billing', id, ctx)!.role == 'editor'
	archive_place(store, 'billing', 'sibling', false)!
	assert store.role_at(key, 'sibling', ctx)!.role == 'admin'
	store.call('removeWorkspace', '{"workspace":"billing","parent":"pi"}', ctx)!
	assert store.read('thing', lookup, ctx)!.len == 0
	assert store.read('rolesAt', '{"at":"' + id + '"}', ctx)!.len == 0
	if _ := archive_place(store, 'pi', 'billing', false) {
		assert false
	}
	restarted.crash()!
	final_host := restarted.restart()!
	defer { final_host.close() or {} }
	after := final_host.things_store(ctx)!
	current := 'Bearer ' + final_host.token('person', kim)!
	assert after.role_at(current, 'other', ctx)!.role == 'editor'
	if _ := after.role_at(current, 'review', ctx) {
		assert false
	}
	if _ := board(after, 'billing') {
		assert false
	}
	println('Items | scoped invitation, child cap, visibility, nested restore and permanent removal passed across two restarts')
}

fn test_session_refusal_and_source_type_restrictions() ! {
	host := item_fixture()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	owner := t.owner(ctx)!.person
	admin := 'Bearer ' + host.token('person', owner)!
	session := 'Bearer ' + host.token('worker', 'desk')!
	other := 'Bearer ' + host.token('worker', 'sibling')!
	t.call('setRole', '{"workspace":"billing","party":{"kind":"agent","session":"desk"},"role":"admin","source":{"kind":"plugin","plugin":"test.author"},"by":{"kind":"manual"}}', ctx)!
	link := t.invite(admin, 'billing', InviteOffer{ role: 'viewer' }, ctx)!
	guest := thing_args(t.call('redeemInvite', encode({
		'name': json2.Any('Newcomer')
		'link': link.url.all_after('#')
	}), ctx)!)!
	id := str_field(guest, 'person')
	reader := 'Bearer ' + host.token('person', id)!
	old := item_version(host)!
	for source in ['{"kind":"manual"}', '{"kind":"person","person":"' + id + '"}',
		'{"kind":"agent","session":"desk"}'] {
		if _ := t.call('deleteEverythingFrom', '{"source":' + source + '}', ctx) {
			assert false
		}
	}
	if _ := t.revoke_invite(session, 'billing', link.invite, true, ctx) {
		assert false
	}
	if _ := t.revoke_invite(other, 'billing', link.invite, false, ctx) {
		assert false
	}
	if _ := t.invite(session, 'billing', InviteOffer{ role: 'admin' }, ctx) {
		assert false
	}
	if _ := t.remove_person(reader, owner, ctx) {
		assert false
	}
	if _ := t.remove_person(admin, owner, ctx) {
		assert false
	}
	assert item_version(host)! == old
	assert t.role_at(reader, 'billing', ctx)!.role == 'viewer'
	t.revoke_invite(session, 'billing', link.invite, false, ctx)!
	assert item_version(host)! == old + 1
	assert t.role_at(reader, 'billing', ctx)!.role == 'viewer'
	t.remove_person(admin, id, ctx)!
	if _ := host.authenticate(reader) {
		assert false
	}
	second := t.invite(admin, 'billing', InviteOffer{ role: 'viewer' }, ctx)!
	archive_place(t, 'billing', 'desk', true)!
	if _ := t.revoke_invite(session, 'billing', second.invite, false, ctx) {
		assert false
	}
	archive_place(t, 'billing', 'desk', false)!
	t.revoke_invite(session, 'billing', second.invite, false, ctx)!
	third := t.invite(admin, 'billing', InviteOffer{ role: 'viewer' }, ctx)!
	t.call('removeWorkspace', '{"workspace":"desk"}', ctx)!
	if _ := t.revoke_invite(session, 'billing', third.invite, false, ctx) {
		assert false
	}
	assert t.read('rolesOf', '{"party":{"kind":"agent","session":"desk"}}', ctx)!.len == 0
	println('Items | worker refusals, pending person, owner protection and three disallowed cleanup sources passed')
}

fn test_held_workspace_rechecks_and_item_link_follows_home() ! {
	host := item_fixture()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	root := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	billing := host.hold_workspace(root, 'billing', ctx)!
	user := t.person('Sam', ['billing'], 'admin', ctx)!.person
	key := 'Bearer ' + host.token('person', user)!
	sam := host.hold_workspace(key, 'billing', ctx)!
	id := board(t, 'billing')!
	path := sam.invite(InviteOffer{ role: 'viewer', target: id }, ctx)!
	host.reload_people(ctx)!
	if _ := t.owner(ctx) {
		assert false
	}
	store := host.things_store(ctx)!
	billing.set_role(user, 'editor', '', ctx)!
	if _ := sam.invite(InviteOffer{ role: 'viewer' }, ctx) {
		assert false
	}
	if _ := sam.set_role(user, 'admin', '', ctx) {
		assert false
	}
	assert str_field(thing_args(store.join_invite(root, path.url.all_after('#'), ctx)!)!, 'reason') == 'inviter'
	billing.set_role(user, 'admin', '', ctx)!
	store.call('move', '{"from":"billing","workspace":"other","thing":"' + id + '"}', ctx)!
	old := item_version(host)!
	assert str_field(thing_args(store.join_invite(key, path.url.all_after('#'), ctx)!)!, 'reason') == 'gone'
	if _ := store.call('move', '{"from":"billing","workspace":"pi","thing":"' + id + '"}', ctx) {
		assert false
	}
	assert item_version(host)! == old
	store.call('move', '{"from":"other","workspace":"billing","thing":"' + id + '"}', ctx)!
	assert str_field(thing_args(store.join_invite(key, path.url.all_after('#'), ctx)!)!, 'kind') == 'joined'
	store.call('remove', '{"workspace":"billing","thing":"' + id + '"}', ctx)!
	assert str_field(thing_args(store.join_invite(key, path.url.all_after('#'), ctx)!)!, 'reason') == 'invalid'
	println('Items | stale binding denied, held workspace reauthorized and moved target rechecked')
}

fn test_board_measurements() ! {
	if os.getenv('HASHISH_LINK_BENCH') != '1' { return }
	host := item_fixture()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	admin := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	id := board(t, 'billing')!
	for i in 0 .. 50 { t.person('Reviewer ' + i.str(), ['desk'], 'editor', ctx)! }
	mut checks := []i64{}
	mut cycles := []i64{}
	for i in 0 .. 35 {
		mut watch := time.new_stopwatch()
		result := t.role_on(admin, 'review', id, ctx)!
		check := watch.elapsed().microseconds()
		assert result.role == 'admin'
		watch.restart()
		archive_place(t, 'pi', 'billing', true)!
		archive_place(t, 'pi', 'billing', false)!
		cycle := watch.elapsed().microseconds()
		if i >= 5 {
			checks << check
			cycles << cycle
		}
	}
	println('51 people | item role us ' + checks.str())
	println('51 people | archive and restore us ' + cycles.str())
}
