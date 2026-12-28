module storage

import hashish.internal.contracts
import hashish.internal.model { sha }
import os
import rand
import time

fn roster_fixture() (RosterKey, []RosterPerson, []RosterGroup) {
	key := RosterKey{'shop',sha('review'),sha('north'),sha('owner')}
	users := [RosterPerson{sha('reader'),'Reader'}]
	groups := [RosterGroup{sha('team'),'Reviewers',[users[0].user]}]
	return key, users, groups
}

fn test_generation_replay_and_rollback() ! {
	root := os.join_path(os.temp_dir(), 'vroom-radius-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	key, people, teams := roster_fixture()
	group := teams[0].id
	user := people[0].user
	assert !key.directory(root)!.active
	assert !os.exists(root)
	older := key.begin_refresh(root, '', false)!
	next := key.begin_refresh(root, '', false)!
	if _ := key.finish_refresh(root, older, true, true, true, true, people, teams) { assert false }
	assert key.finish_refresh(root, next, true, true, true, true, people, teams)! == 2
	if _ := key.finish_refresh(root, next, false, false, false, false, [], []) { assert false }
	assert key.set_role(root, group, 'writer', 'mapper', false, true, true)!
	assert !key.set_role(root, group, 'writer', 'mapper', false, true, true)!
	view := key.directory(root)!
	assert view.active && view.people == people && view.groups == teams
	assert view.grants == [RosterGrant{group,'writer',key.owner,'mapper'}]
	assert roster_roles(root, 'shop', key.pin, user)!.len == 1
	assert roster_roles(root, 'shop', key.pin, key.owner)!.len == 0
	assert roster_roles(root, 'shop', sha('other'), user)!.len == 0
	assert roster_roles(root, 'other', key.pin, user)!.len == 0

	// A duplicate or a link to an unknown member must roll back the whole
	// refresh. The caller then abandons that exact generation.
	bad := key.begin_refresh(root, next, false)!
	for invalid in [[teams[0],teams[0]], [RosterGroup{group,'Reviewers',[key.owner]}]] {
		if _ := key.finish_refresh(root, bad, true, true, true, true, people, invalid) { assert false }
		assert key.directory(root)! == view
	}
	assert key.finish_refresh(root, bad, false, true, true, true, people, teams)! == 0
	assert !key.directory(root)!.active
	assert key.directory(root)!.grants == view.grants
	assert roster_roles(root, 'shop', key.pin, user)!.len == 0
	partial := key.begin_refresh(root, bad, false)!
	changed := [RosterPerson{user,'Renamed'}]
	assert key.finish_refresh(root, partial, true, true, false, true, changed, [])! == 1
	paused := key.directory(root)!
	assert paused.people == changed && paused.grants == view.grants
	assert !paused.active && paused.groups.len == 0
	if _ := key.set_role(root, group, 'writer', 'mapper', false, true, true) { assert false }
	restored := key.begin_refresh(root, partial, false)!
	assert key.finish_refresh(root, restored, true, true, true, true, changed, teams)! == 2
	assert roster_roles(root, 'shop', key.pin, user)!.len == 1
	key.begin_refresh(root, '', true)!
	if _ := key.begin_refresh(root, restored, false) { assert false }
	assert !key.directory(root)!.active
	assert key.set_role(root, group, 'writer', 'mapper', true, true, false)!
	assert !key.set_role(root, group, 'writer', 'mapper', true, true, false)!
}

fn test_roster_expires_on_clock_rollback_or_timeout_and_rejects_corruption() ! {
	assert contracts.roster_fresh(1,360000)
	assert !contracts.roster_fresh(1,360001)
	assert !contracts.roster_fresh(2,1)
	assert !contracts.roster_fresh(0,0)
	assert !contracts.roster_fresh(max_i64,max_i64)
	assert contracts.roster_deadline(max_i64 - 360000) == max_i64
	root := os.join_path(os.temp_dir(), 'vroom-radius-clock-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	key, people, teams := roster_fixture()
	ticket := key.begin_refresh(root, '', false)!
	key.finish_refresh(root, ticket, true, true, true, true, people, teams)!
	mut db := key.writer(root)!
	db.exec('UPDATE connections SET checked=1')!
	db.commit()!
	db.close()
	assert !key.directory(root)!.active
	if _ := key.set_role(root, teams[0].id, 'writer', 'mapper', false, true, true) { assert false }
	mut altered := key.writer(root)!
	altered.exec('CREATE TABLE extra (bad TEXT)')!
	altered.commit()!
	altered.close()
	if _ := key.directory(root) { assert false }
	if _ := roster_roles(root, key.product, key.pin, people[0].user) { assert false }
}

fn test_large_roster_and_indexed_grant_lookup() ! {
	root := os.join_path(os.temp_dir(), 'vroom-radius-scale-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	key, _, _ := roster_fixture()
	mut people := []RosterPerson{}
	mut users := []string{}
	for i in 0 .. 1001 {
		person := RosterPerson{sha('member-' + i.str()), 'Person ' + i.str()}
		people << person
		users << person.user
	}
	teams := [RosterGroup{sha('team'),'Reviewers',users}]
	mut previous := key.begin_refresh(root, '', false)!
	key.finish_refresh(root, previous, true, true, true, true, people, teams)!
	assert key.set_role(root, teams[0].id, 'writer', 'mapper', false, true, true)!
	bench := os.getenv('VROOM_ROSTER_BENCH') == '1'
	rounds := if bench { 33 } else { 2 }
	for i in 0 .. rounds {
		timer := time.new_stopwatch()
		ticket := key.begin_refresh(root, previous, false)!
		stage := key.finish_refresh(root, ticket, true, true, true, true, people, teams)!
		synced := timer.elapsed().nanoseconds()
		grants := roster_roles(root, key.product, key.pin, users[(i * 31) % 1001])!
		lookup := timer.elapsed().nanoseconds() - synced
		assert stage == 2 && grants.len == 1 && grants[0].grant.role == 'writer'
		assert contracts.roster_fresh(grants[0].checked, time.now().unix_milli())
		if bench && i >= 3 { println('${i - 2},${synced},${lookup}') }
		previous = ticket
	}
	view := key.directory(root)!
	assert view.people.len == 1001 && view.groups[0].members.len == 1001 && view.grants.len == 1
}
