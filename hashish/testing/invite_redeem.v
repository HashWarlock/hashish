module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn link_refusal(reason string) json2.Any {
	return json2.Any({
		'kind':   json2.Any('refused')
		'reason': reason
	})
}

fn invitation_source(id string) json2.Any {
	return json2.Any({
		'kind':   json2.Any('invite')
		'invite': id
	})
}

fn (v &PeopleView) matched_link(link string) ?map[string]json2.Any {
	if link.len != 101 || link[36] != `.` || !directory_id(link[..36]) { return none }
	doc := v.docs['invite/' + link[..36]] or { return none }
	row := doc.as_map()
	if !invite_proof(link[..36], link[37..], str_field(row, 'hash')) { return none }
	return row
}

fn (mut v PeopleView) spend_link(args map[string]json2.Any, actor Actor) !json2.Any {
	person := str_field(args, 'person')
	link := field(args, 'link')
	if actor.kind != 'server' || args.len != 2 || !thing_text(person) || link !is string || link.str().len > 1000 {
		return error(unavailable)
	}
	lost := json2.Any({
		'kind': json2.Any('lost')
	})
	mut row := (v.matched_link(link.str()) or { return lost }).clone()
	pending := str_field(row, 'pending')
	if !contracts.link_spend(true, pending != '', pending == person) { return lost }
	row['pending'] = ''
	v.docs['invite/' + str_field(row, 'invite')] = json2.Any(row)
	return json2.Any({
		'kind': json2.Any('spent')
	})
}

fn (mut v PeopleView) bring_in(row map[string]json2.Any, person string) ! {
	at := str_field(row, 'workspace')
	role := str_field(row, 'role')
	source := invitation_source(str_field(row, 'invite'))
	party := directory_party(person)
	target := str_field(row, 'target')
	key := role_key(if target == '' { at } else { target }, 'person/' + person)
	old := v.docs[key] or { json2.Any(map[string]json2.Any{}) }
	previous_role := str_field(old.as_map(), 'role')
	if contracts.link_raise(directory_rungs.index(previous_role) + 1, directory_rungs.index(role) + 1) {
		mut grant := {
			'workspace': json2.Any(at)
			'party':     party
			'role':      role
			'source':    source
			'by':        field(row, 'by')
		}
		if target != '' { grant['thing'] = target }
		v.write_role('setRole', grant, Actor{ kind: 'server' })!
	}
	group := str_field(row, 'group')
	if group == '' { return }
	origin := thing_key(source, false)!
	v.put_member(group, person, origin, source)
	// Remember who set it, even after a revoke leaves the membership.
	key_member := member_key(group, person, origin)
	mut member := v.row(key_member)!.clone()
	member['by'] = field(row, 'by')
	v.docs[key_member] = json2.Any(member)
}

fn (mut v PeopleView) redeem_link(args map[string]json2.Any, actor Actor) !json2.Any {
	link := field(args, 'link')
	server := actor.kind == 'server'
	if link !is string || link.str().len > 1000 || args.len != 1 + int('person' in args) + int('name' in args)
		|| (!server && (args.len != 1 || actor.kind != 'person'))
		|| ('name' in args && !directory_name(str_field(args, 'name')))
		|| ('person' in args && !thing_text(str_field(args, 'person'))) {
		return error(unavailable)
	}
	mut person := if server { str_field(args, 'person') } else { actor.id }
	mode := if person != '' {
		2
	} else if 'name' in args {
		1
	} else {
		0
	}
	mut row := (v.matched_link(link.str()) or { return link_refusal('invalid') }).clone()
	limit := people_time(field(row, 'limit'))!
	used := people_time(field(row, 'used'))!
	expiry := people_time(field(row, 'expires'))!
	pending := str_field(row, 'pending')
	current := v.now >= people_time(field(row, 'created'))! && v.now < expiry
	id := str_field(row, 'invite')
	at := str_field(row, 'workspace')
	target := str_field(row, 'target')
	gate := contracts.link_gate(true, used, limit, pending != '', current)
	match contracts.item_visit(gate, v.live_place(at), target == '' || v.live_place(v.item_home(target))) {
		0 { return link_refusal('invalid') }
		1 { return link_refusal('expired') }
		2 {}
		3 {
			v.docs.delete('invite/' + id)
			return link_refusal('gone')
		}
		else { return link_refusal('gone') }
	}
	group := str_field(row, 'group')
	maker := link_maker(field(row, 'by'))!
	here := target == '' || v.available_item(at, target)
	check_target := if here { target } else { '' }
	allowed := maker == '' || v.may_bring(maker, at, group, check_target)!
	if allowed && !here { return link_refusal('gone') }
	usable := group == '' || v.permitted_party(at, 'group/' + group)
	known := if pending != '' {
		'person/' + pending in v.docs
	} else {
		'person/' + person in v.docs
	}
	step := contracts.link_decide(mode, allowed, usable, pending != '', known)
	match step {
		0 { return link_refusal('invalid') }
		1 { return link_refusal('inviter') }
		2 { return link_refusal('groupGone') }
		3 {
			note := if limit == 1 { str_field(row, 'note') } else { '' }
			return json2.Any({
				'kind': json2.Any('asks')
				'note': note
			})
		}
		4 { person = pending }
		5 {
			person = v.change('createPerson', {
				'name':   field(args, 'name')
				'madeBy': invitation_source(id)
			}, Actor{ kind: 'server' })!.str()
		}
		6 {}
		else { return error(unavailable) }
	}
	if step >= 5 {
		if used >= 9007199254740991 { return error(unavailable) }
		v.bring_in(row, person)!
		row['used'] = used + 1
		if step == 5 && limit == 1 { row['pending'] = person }
		v.docs['invite/' + id] = json2.Any(row)
		v.link_intent = LinkIntent{actor, maker, at, group, target, expiry, true}
	}
	mut path := []json2.Any{}
	home := if target == '' { at } else { v.item_home(target) }
	for point in v.walk(home)!.reverse() { path << json2.Any(point.at) }
	mut result := {
		'kind':      json2.Any('joined')
		'path':      json2.Any(path)
		'workspace': home
		'thing':     target
	}
	if step != 6 {
		result['kind'] = 'made'
		result['person'] = person
		result['name'] = field(v.row('person/' + person)!, 'name')
		result['several'] = limit != 1
	}
	return json2.Any(result)
}
