module testing

import hashish.internal.model { digest, field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

fn (v &PeopleView) question_member(row map[string]json2.Any, person string) bool {
	if question_asker(row, person) || person in question_members(row) { return true }
	if person !in observers_of(row) { return false }
	if str_field(field(row, 'outcome').as_map(), 'kind') == 'closed' { return true }
	level := v.question_rank(person, str_field(row, 'workspace')) or { return false }
	return level > 0
}

fn (v &PeopleView) question_place(person string, at string) !string {
	if !v.live_place(at) { return 'Workspace' }
	p := v.roles_for(person)!
	path := v.walk(at)!
	mut lines := []string{}
	for i, step in path {
		// Path-only navigation through an ancestor does not grant its label here.
		if roomroles.decide(p.own, p.groups, path[i..], p.grants)!.role == 'none' {
			if i == 0 { return 'Workspace' }
		} else {
			lines << if step.at == v.config.pi { 'Root' } else { v.workspace_name(step.at) }
		}
	}
	return lines.reverse().join(' › ')
}

// Decide membership and disclosure before returning a projection. The
// frozen tally never changes with the installed version. Unreadable
// forms keep their original input and lose their response affordance.
fn (v &PeopleView) question_view(stored map[string]json2.Any, person string) !map[string]json2.Any {
	if !v.question_member(stored, person) { return error('forbidden/notGiven') }
	mut available := true
	row := v.interpret_request(stored) or {
		available = false
		stored.clone()
	}
	by := field(row, 'by').as_map()
	name := str_field(row, 'type')
	at := str_field(row, 'workspace')
	members := question_members(row)
	description := if !available {
		name
	} else if name == make_request_type {
		'Make ' + str_field(field(row, 'input').as_map(), 'kind')
	} else if name == elevation_type {
		'Admin for an agent'
	} else if name == question_type {
		str_field(field(row, 'input').as_map(), 'question')
	} else {
		str_field(row, 'description')
	}
	open := !question_closed(row) && people_time(field(row, 'expiresAt'))! > v.now
	rank := v.question_rank(person, at)!
	respond := v.may_reply(row, rank, person in members)
	asker := question_asker(row, person)
	input := field(row, 'input')
	replies := field(row, 'replies').as_map()
	own := field(replies, person).as_map()
	declines := replies.values().filter(str_field(it.as_map(), 'kind') == 'decline').len
	mut page := {
		'request':     field(row, 'request')
		'type':        name
		'workspace':   at
		'place':       v.question_place(person, at)!
		'asker':       if str_field(by, 'kind') == 'person' {
			v.question_name(str_field(by, 'person'))
		} else {
			'Plugin'
		}
		'why':         field(row, 'why')
		'input':       input
		'description': description
		'rule':        field(row, 'rule')
		'atLeast':     'participant'
		'raisedAt':    field(row, 'raisedAt')
		'expiresAt':   field(row, 'expiresAt')
		'eligible':    members.len + int(people_time(field(row, 'removed'))!)
		'answered':    replies.len - declines
		'declined':    declines
		'canAnswer':   respond && available && open
		'canWithdraw': asker && open
		'outcome':     field(row, 'outcome')
		'available':   available
		'youAnswered': person in replies
		'youDeclined': str_field(own, 'kind') == 'decline'
	}
	if name == mcp_sign_in_type {
		page['atLeast'] = 'editor'
		page['waiting'] = 'Waiting for a person to sign in'
	}
	if name == make_request_type { page['atLeast'] = 'viewer' }
	if name == elevation_type {
		page['atLeast'] = 'admin'
		page['input'] = v.elevation_input_for(input, person)!
	}
	if v.show_request_tally(row, person, person in replies)! {
		page['answers'] = v.question_answers(row)
	} else {
		page['outcome'] = redacted_outcome(field(row, 'outcome'))
	}
	if name == question_type { page['waiting'] = 'Waiting for an answer' }
	if active := v.declarations[name] {
		if active.form.title != '' && available { page['title'] = active.form.title }
	}
	if str_field(by, 'kind') == 'agent' {
		page['asker'] = 'Agent'
		delivery := delivery_status(row, true)
		if delivery != '' { page['delivery'] = delivery }
		if v.inbox_transcript(row, person)! {
			page['asker'] = v.workspace_name(str_field(by, 'session')) + "'s agent"
			page['conversation'] = field(row, 'conversation')
		}
	}
	if 'answer' in own { page['yourAnswer'] = field(own, 'answer') }
	return page
}

fn (v &PeopleView) question_inbox(person string, method string, args map[string]json2.Any) !json2.Any {
	paging := method in ['page', 'actionablePage']
	mut limit := 0
	after := str_field(args, 'after')
	closed := field(args, 'closed') == json2.Any(true)
	if paging {
		size := people_time(field(args, 'limit'))!
		if size < 1 || size > 100 || args.len != 1 + int(method == 'page') + int('after' in args)
			|| ('after' in args && field(args, 'after') !is string)
			|| (method == 'page' && field(args, 'closed') !is bool) {
			return error('invalid/requestArgs')
		}
		limit = int(size)
	} else if method != 'revision' || args.len != 0 {
		return error('invalid/requestArgs')
	}
	mut rows := []json2.Any{}
	mut last := ''
	for key in sorted_keys(v.docs.keys()).reverse() {
		if !key.starts_with('request/') { continue }
		row := v.row(key)!
		id := str_field(row, 'request')
		if (after != '' && id >= after) || (method != 'revision' && question_closed(row) != closed)
			|| !v.question_member(row, person) {
			continue
		}
		page := v.question_view(row, person)!
		if method == 'actionablePage' && (field(page, 'canAnswer') != json2.Any(true)
			|| field(page, 'youAnswered') == json2.Any(true)) {
			continue
		}
		if paging && rows.len == limit {
			return json2.Any({
				'rows': json2.Any(rows)
				'next': last
			})
		}
		rows << json2.Any(page)
		last = id
	}
	if method == 'revision' { return json2.Any(digest(json2.Any(rows))) }
	return json2.Any({
		'rows': json2.Any(rows)
	})
}
