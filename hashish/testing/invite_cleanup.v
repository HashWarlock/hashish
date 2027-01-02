module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// Preview and commit must agree even when a source's rows are still
// present in the preview. Only independent live rows retain an account.
fn (v &PeopleView) retained_people(retired map[string]bool) !([]string, map[string]bool) {
	mut retained := map[string]bool{}
	mut candidates := []string{}
	for key, doc in v.docs {
		row := doc.as_map()
		if key.starts_with('person/') {
			if thing_key(field(row, 'madeBy'), false)! in retired {
				candidates << str_field(row, 'person')
			}
			continue
		}
		if key.starts_with('enrollment/') {
			retained[str_field(row, 'person')] = true
			continue
		}
		if !key.starts_with('role/') && !key.starts_with('member/') { continue }
		mut live := true
		if key.starts_with('role/') {
			at := str_field(row, 'at')
			live = v.live_place(at) || v.live_place(v.item_home(at))
		}
		person := if key.starts_with('member/') {
			str_field(row, 'person')
		} else {
			str_field(field(row, 'party').as_map(), 'person')
		}
		if person == '' { continue }
		source := thing_key(field(row, 'source'), false)!
		if contracts.detail_keeps(live, source in retired, source == 'person/' + person, source.starts_with('system/')) {
			retained[person] = true
		}
	}
	candidates.sort()
	return candidates, retained
}

fn (mut v PeopleView) settle_sources(retired map[string]bool) ! {
	candidates, retained := v.retained_people(retired)!
	for person in candidates {
		if contracts.link_forget(true, person == v.machine || v.owner_flag(person), person in retained) {
			v.retire_person(person)!
		}
	}
}

fn (mut v PeopleView) revoke_link(args map[string]json2.Any, actor Actor) !json2.Any {
	at := str_field(args, 'workspace')
	id := str_field(args, 'invite')
	// Compare under the same lock as the write. A later join can change
	// who would lose access, even after the final confirmation read.
	guarded := 'revision' in args
	seen := if guarded { people_time(field(args, 'revision'))! } else { i64(0) }
	if !contracts.target_revoke_write(guarded, actor.kind == 'person', seen, v.before.revision) {
		return error(unavailable)
	}
	if args.len != 3 + int(guarded) || field(args, 'removePeople') !is bool || !directory_id(id) {
		return error(unavailable)
	}
	// Parse once. V 0.5.3 can lose a narrowed json2.Any boolean in a
	// struct literal. Authorization and execution must use the same value.
	remove := field(args, 'removePeople') == json2.Any(true)
	link := 'invite/' + id
	if str_field(v.row(link)!, 'workspace') != at { return error(unavailable) }
	if actor.kind == 'worker' {
		check := PartyIntent{
			actor:     actor
			method:    'revokeInvite'
			workspace: at
			invite:    id
			remove:    remove
		}
		if !v.party_allowed(check)! { return error(unavailable) }
		v.party_intent = check
	} else {
		if !v.may_issue(actor, at, '', '')! { return error(unavailable) }
		v.link_intent = LinkIntent{actor, '', at, '', '', 0, false}
	}
	v.docs.delete(link)
	if remove {
		for key in v.docs.keys() {
			if !key.starts_with('role/') && !key.starts_with('member/') { continue }
			if thing_key(field(v.row(key)!, 'source'), false)! == link { v.docs.delete(key) }
		}
		v.settle_sources({
			link: true
		})!
	}
	return json2.Any(json2.null)
}

// Trusted fixture setup only. Retire links the automated source issued,
// including grants left by a previously revoked link, then its own groups.
fn (mut v PeopleView) delete_source(args map[string]json2.Any, actor Actor) !json2.Any {
	origin := field(args, 'source')
	source := thing_key(origin, false)!
	if args.len != 1 || actor.kind != 'server' || (!source.starts_with('plugin/') && !source.starts_with('thing/'))
		|| source.starts_with('plugin/pi.things/') {
		return error(unavailable)
	}
	mut retired := {
		source: true
	}
	mut groups := []string{}
	for key in v.docs.keys() {
		row := v.row(key)!
		if key.starts_with('invite/') {
			if field(row, 'by') == origin { v.docs.delete(key) }
		} else if key.starts_with('group/') {
			if field(row, 'managedBy') == origin { groups << str_field(row, 'group') }
		} else if key.starts_with('member/') || key.starts_with('role/') {
			link := thing_key(field(row, 'source'), false)!
			if link == source {
				v.docs.delete(key)
			} else if link.starts_with('invite/') && field(row, 'by') == origin {
				retired[link] = true
				v.docs.delete(key)
			}
		}
	}
	for id in groups { v.delete_group(id)! }
	v.settle_sources(retired)!
	return json2.Any(json2.null)
}
