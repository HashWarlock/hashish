module testing

import hashish.internal.contracts
import hashish.internal.model { field, sha, str_field, valid_digest }
import json2

// Authorization is evaluated against the pre-write directory. Granting
// the invite must never grant its maker the right to authorize that write.
struct LinkIntent {
	actor     Actor
	maker     string
	workspace string
	group     string
	target    string
	expires   i64
	redeem    bool
}

fn (v &PeopleView) may_bring(person string, at string, group string, target string) !bool {
	agent := person.starts_with('agent/')
	if !v.live_place(at) || !v.maker_live(person) { return false }
	projection := if agent { v.project_party(person)! } else { v.roles_for(person)! }
	admin := v.share_item(projection, at, target)!
	if !admin || group == '' { return contracts.link_check(admin, group != '', false, false) }
	row := v.docs['group/' + group] or { return false }
	by := field(row.as_map(), 'managedBy').as_map()
	manager := match str_field(by, 'kind') {
		'people' { !agent && v.owner_flag(person) }
		'workspace' { v.workspace_admin(projection, str_field(by, 'workspace'))! }
		else { false }
	}
	return contracts.detail_inviter(agent, v.maker_live(person), admin, true, manager, v.permitted_party(at, 'group/' + group), str_field(by, 'kind') == 'people')
}

fn (v &PeopleView) may_issue(actor Actor, at string, group string, target string) !bool {
	if actor.kind == 'server' {
		return v.live_place(at) && (target == '' || v.available_item(at, target)) && (group == '' || v.permitted_party(at, 'group/' + group))
	}
	return actor.kind == 'person' && actor.sign_in != '' && v.may_bring(actor.id, at, group, target)!
}

fn (v &PeopleView) link_authority(check LinkIntent) !bool {
	if !check.redeem {
		return v.may_issue(check.actor, check.workspace, check.group, check.target)!
	}
	if check.maker != '' {
		return v.may_bring(check.maker, check.workspace, check.group, check.target)!
	}
	return v.may_issue(Actor{ kind: 'server' }, check.workspace, check.group, check.target)!
}

fn (v &PeopleView) maker_live(key string) bool {
	if key.starts_with('agent/') { return v.live_place(key.all_after('/')) }
	return 'person/' + key in v.docs
}

fn link_maker(by json2.Any) !string {
	key := thing_key(by, false)!
	if key.starts_with('person/') {
		if !directory_id(key.all_after('/')) { return error(unavailable) }
		return key.all_after('/')
	}
	if key.starts_with('agent/') {
		if !label(key.all_after('/')) { return error(unavailable) }
		return key
	}
	if !key.starts_with('thing/') && !key.starts_with('plugin/') { return error(unavailable) }
	return ''
}

// A structurally valid link can outlive a group or a placement. Recheck
// the group and subtree at use without rejecting an unrelated directory read.
fn (mut v PeopleView) validate_link(name string, row map[string]json2.Any) ! {
	id := str_field(row, 'invite')
	at := str_field(row, 'workspace')
	group := field(row, 'group')
	note := field(row, 'note')
	created := people_time(field(row, 'created'))!
	expiry := people_time(field(row, 'expires'))!
	limit := people_time(field(row, 'limit'))!
	used := people_time(field(row, 'used'))!
	pending := field(row, 'pending')
	verifier := str_field(row, 'hash')
	maker := link_maker(field(row, 'by'))!
	if 'target' in row {
		target := field(row, 'target')
		if target !is string || (target.str() != '' && !directory_id(target.str())) {
			return error(unavailable)
		}
	}
	if row.len != 13 + int('target' in row) || !directory_id(id) || name != 'invite/' + id || !v.known(at)
		|| 'group/' + id in v.docs || 'person/' + id in v.docs
		|| str_field(row, 'role') !in directory_rungs || created > expiry
		|| group !is string || (group.str() != '' && !known_group_id(group.str()))
		|| note !is string || (note.str() != '' && !directory_name(note.str()))
		|| (limit != 0 && used > limit) || field(row, 'copyable') !is bool
		|| pending !is string || (maker != '' && !maker.starts_with('agent/') && !v.maker_live(maker))
		|| !valid_digest(verifier) {
		return error(unavailable)
	}
	if pending.str() != '' {
		person := v.row('person/' + pending.str())!
		if used != 1 || limit != 1 || thing_key(field(person, 'madeBy'), false)! != name {
			return error(unavailable)
		}
	}
	if id > v.last { v.last = id }
}

struct ExpiredLink {
	name string
	at   i64
}

fn expiry_order(a &ExpiredLink, b &ExpiredLink) int {
	if a.at < b.at { return -1 }
	if a.at > b.at { return 1 }
	if a.name == b.name { return 0 }
	return if a.name < b.name { -1 } else { 1 }
}

fn (mut v PeopleView) sweep_links() ! {
	mut expired := []ExpiredLink{}
	for key, doc in v.docs {
		if !key.starts_with('invite/') { continue }
		row := doc.as_map()
		at := people_time(field(row, 'expires'))!
		if at <= v.now && people_time(field(row, 'used'))! == 0 { expired << ExpiredLink{key, at} }
	}
	expired.sort_with_compare(expiry_order)
	for index, item in expired {
		if !contracts.link_sweep(item.at <= v.now, people_time(field(v.row(item.name)!, 'used'))!, index) {
			break
		}
		v.docs.delete(item.name)
	}
}

fn (mut v PeopleView) issue_link(args map[string]json2.Any, actor Actor) !json2.Any {
	at := str_field(args, 'workspace')
	role := str_field(args, 'role')
	target := str_field(args, 'target')
	group := str_field(args, 'group')
	note := str_field(args, 'note')
	server := actor.kind == 'server'
	if args.len != 2 + int(server) + int('target' in args) + int('group' in args) + int('note' in args) + int('uses' in args) + int('expires' in args)
		|| role !in directory_rungs || ('note' in args && !directory_name(note))
		|| ('group' in args && !known_group_id(group))
		|| ('target' in args && !directory_id(target)) || !v.may_issue(actor, at, group, target)! {
		return error(unavailable)
	}
	by := if server { field(args, 'by') } else { directory_party(actor.id) }
	maker := link_maker(by)!
	if maker != '' && !v.maker_live(maker) { return error(unavailable) }
	mut duration := i64(604800000)
	if 'expires' in args { duration = people_time(field(args, 'expires'))! }
	expiry := contracts.link_deadline_ms(v.now, duration)
	if expiry < 0 { return error(unavailable) }
	mut limit := i64(1)
	if 'uses' in args {
		if field(args, 'uses') == json2.Any('unlimited') {
			limit = 0
		} else {
			limit = people_time(field(args, 'uses'))!
			if limit == 0 { return error(unavailable) }
		}
	}
	v.sweep_links()!
	id := v.new_id()!
	copyable := v.config.invite_key != none
	link := id + '.' + v.invite_secret(id, copyable)!
	v.docs['invite/' + id] = json2.Any({
		'invite':    json2.Any(id)
		'workspace': at
		'target':    target
		'role':      role
		'group':     group
		'note':      note
		'by':        by
		'created':   v.now
		'expires':   expiry
		'limit':     limit
		'used':      i64(0)
		'pending':   ''
		'hash':      sha(link)
		'copyable':  copyable
	})
	v.link_intent = LinkIntent{actor, maker, at, group, target, expiry, false}
	return json2.Any({
		'invite': json2.Any(id)
		'link':   link
	})
}
