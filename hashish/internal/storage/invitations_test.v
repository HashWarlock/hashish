module storage

import hashish.internal.contracts
import hashish.internal.model { sha }
import json2
import os
import rand
import time

struct InviteCases {
	revision string
	rows     []InviteCase
}

struct InviteCase {
	role      string
	scenario  string
	created   i64
	expires   i64
	now       i64
	owner     bool
	known     bool
	used      bool
	withdrawn bool
	available bool
	joined    bool
	assigned  string
	reason    string
}

fn test_signed_in_redemption_matches_pi_invite_writes() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/storage/testdata/pi-invitations.json').to_string()
	data := json2.decode[InviteCases](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.rows.len == 20
	for r in data.rows {
		assert contracts.invite_deadline(r.created) == r.expires
		open := contracts.invite_open(r.created, r.expires, r.now, r.used, r.withdrawn)
		assert open == r.available, r.scenario
		allowed := contracts.invite_authority(r.owner, true, r.known, true, 1, true)
		joined := contracts.invite_redeem(open, r.known, true, allowed, true)
		assert joined == r.joined, r.scenario
		accepted := if r.used { r.created } else if joined { r.now } else { i64(0) }
		active := contracts.invite_active(r.created, r.expires, accepted, r.withdrawn, true)
		role := if active { r.role } else { '' }
		assert role == r.assigned, r.scenario
	}
}

fn invitation_root() string {
	return os.join_path(os.temp_dir(), 'hashish-invite-' + rand.uuid_v4())
}

fn test_invitation_scope_permissions_corruption_and_expiry() ! {
	root := invitation_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('viewer')
	owner := sha('owner')
	assert role_invitations(root, 'shop', pin, user)!.len == 0
	if _ := offer_role(root, 'shop', pin, user, owner, 'mapper', 'editor', false) { assert false }
	assert !os.exists(root)
	item := offer_role(root, 'shop', pin, user, owner, 'mapper', 'editor', true)!
	assert item.id.len == 32
	assert item.expires - item.created == 604800000
	if _ := offer_role(root, 'shop', pin, user, owner, 'mapper', 'editor', true) { assert false }
	assert role_invitations(root, 'shop', pin, user)! == [item]
	assert role_invitations(root, 'other', pin, user)!.len == 0
	assert role_invitations(root, 'shop', sha('other'), user)!.len == 0
	assert role_invitations(root, 'shop', pin, owner)!.len == 0
	if _ := change_invitation(root, 'shop', pin, item, owner, true, true, false) { assert false }
	if _ := change_invitation(root, 'shop', pin, item, user, true, false, false) { assert false }
	if _ := change_invitation(root, 'shop', pin, item, user, false, true, false) { assert false }
	if _ := change_invitation(root, 'shop', pin, item, user, true, true, true) { assert false }
	if _ := change_invitation(root, 'shop', pin, Invitation{ ...item, role: 'other' }, user,
		true, true, false) { assert false }
	assert role_invitations(root, 'shop', pin, user)! == [item]
	$if !windows {
		path := private_sqlite_path(root, invitation_database)!
		assert os.lstat(path)!.mode & 0o777 == 0o600
		os.chmod(path, 0o644)!
		if _ := role_invitations(root, 'shop', pin, user) { assert false }
		os.chmod(path, 0o600)!
	}
	mut db := private_sqlite_writer(root, invitation_database)!
	db.exec('UPDATE invitations SET created=1,expires=604800001')!
	expired := Invitation{ ...item, created: 1, expires: 604800001 }
	assert role_invitations(root, 'shop', pin, user)!.len == 0
	if _ := change_invitation(root, 'shop', pin, expired, user, true, true, false) { assert false }
	db.exec('UPDATE invitations SET accepted=1')!
	assert role_invitations(root, 'shop', pin, user)! == [Invitation{ ...expired, accepted: 1 }]
	db.exec('UPDATE invitations SET expires=604800002')!
	if _ := role_invitations(root, 'shop', pin, user) { assert false }
	db.exec('CREATE TABLE extra(x TEXT)')!
	db.close()
	if _ := role_invitations(root, 'shop', pin, user) { assert false }
}

fn race_invitation(root string, item Invitation, withdraw bool) bool {
	actor := if withdraw { item.owner } else { item.recipient }
	change_invitation(root, 'shop', sha('policy'), item, actor, true, true, withdraw) or { return false }
	return true
}

fn test_invitation_lock_replay_and_source_scoped_withdrawal() ! {
	root := invitation_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('member')
	owner := sha('owner')
	item := offer_role(root, 'shop', pin, user, owner, 'mapper', 'viewer', true)!
	other := offer_role(root, 'shop', pin, user, owner, 'mapper', 'editor', true)!
	a := spawn race_invitation(root, item, false)
	b := spawn race_invitation(root, item, false)
	first := a.wait()
	second := b.wait()
	assert first != second
	active := role_invitations(root, 'shop', pin, user)!
	assert active.len == 2 && active.any(it.id == item.id && it.accepted > 0)
	assert !race_invitation(root, item, false)
	assert race_invitation(root, item, true)
	assert !race_invitation(root, item, true)
	assert role_invitations(root, 'shop', pin, user)! == [other]
	c := spawn race_invitation(root, other, false)
	d := spawn race_invitation(root, other, true)
	c.wait()
	withdrawn := d.wait()
	assert withdrawn
	assert role_invitations(root, 'shop', pin, user)!.len == 0
	assert !race_invitation(root, other, false)
	fresh := offer_role(root, 'shop', pin, user, owner, 'mapper', 'editor', true)!
	assert fresh.id != other.id
	assert !race_invitation(root, other, false)
	assert role_invitations(root, 'shop', pin, user)! == [fresh]
}

fn test_uncommitted_acceptance_and_withdrawal_roll_back_on_close() ! {
	root := invitation_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('member')
	owner := sha('owner')
	item := offer_role(root, 'shop', pin, user, owner, 'mapper', 'viewer', true)!
	for update in ['accepted=created', 'withdrawn=created'] {
		before := role_invitations(root, 'shop', pin, user)!
		mut db := private_sqlite_writer(root, invitation_database)!
		db.exec('BEGIN IMMEDIATE; UPDATE invitations SET ' + update)!
		assert role_invitations(root, 'shop', pin, user)! == before
		db.close()
		assert role_invitations(root, 'shop', pin, user)! == before
		assert race_invitation(root, item, update.starts_with('withdrawn'))
	}
	assert role_invitations(root, 'shop', pin, user)!.len == 0
}

fn test_invitation_capacity_and_clock_boundaries() {
	assert contracts.invite_deadline(0) == 0
	assert contracts.invite_deadline(9223372036249975807) == max_i64
	assert contracts.invite_deadline(9223372036249975808) == 0
	assert contracts.invite_slot(true, false, 127)
	assert !contracts.invite_slot(true, false, 128)
	assert !contracts.invite_open(100, 200, 99, false, false)
	assert !contracts.invite_active(100, 200, 101, false, false)
}

fn test_measure_invitation_round_trip() ! {
	if os.getenv('VROOM_INVITE_BENCH') != '1' { return }
	root := invitation_root()
	defer { os.rmdir_all(root) or {} }
	pin := sha('policy')
	user := sha('member')
	owner := sha('owner')
	for i in 0 .. 110 {
		mut timer := time.new_stopwatch()
		item := offer_role(root, 'shop', pin, user, owner, 'mapper', 'viewer', true)!
		issue := timer.elapsed().nanoseconds()
		timer.restart()
		assert race_invitation(root, item, false)
		accept := timer.elapsed().nanoseconds()
		timer.restart()
		assert role_invitations(root, 'shop', pin, user)![0].accepted > 0
		read := timer.elapsed().nanoseconds()
		timer.restart()
		assert race_invitation(root, item, true)
		withdraw := timer.elapsed().nanoseconds()
		assert role_invitations(root, 'shop', pin, user)!.len == 0
		if i >= 10 { println('sample,${i - 9},${issue},${accept},${read},${withdraw}') }
	}
}
