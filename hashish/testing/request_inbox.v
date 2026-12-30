module testing

import hashish.internal.contracts
import hashish.internal.model { digest, field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

fn question_member(row map[string]json2.Any, person string) bool {
	return question_asker(row, person) || person in question_members(row)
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

// All supported declarations expose the tally to members. An asker
// outside the audience has a read-only membership plus withdrawal.
fn (v &PeopleView) question_view(row map[string]json2.Any, person string) !map[string]json2.Any {
	if !question_member(row, person) { return error('forbidden/notGiven') }
	by := field(row, 'by').as_map()
	name := str_field(row, 'type')
	at := str_field(row, 'workspace')
	members := question_members(row)
	available := v.question_available(row)
	open := !question_closed(row) && people_time(field(row, 'expiresAt'))! > v.now
	rank := v.question_rank(person, at)!
	respond := contracts.request_authority(3, true, false, rank, person in members, false)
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
		'description': if name == question_type {
			str_field(input.as_map(), 'question')
		} else {
			name
		}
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
		'answers':     v.question_answers(row)
	}
	if name == question_type { page['waiting'] = 'Waiting for an answer' }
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
	} else if method !in ['count', 'revision'] || args.len != 0 {
		return error('invalid/requestArgs')
	}
	mut rows := []json2.Any{}
	mut last := ''
	for key in sorted_keys(v.docs.keys()).reverse() {
		if !key.starts_with('request/') { continue }
		row := v.row(key)!
		id := str_field(row, 'request')
		if (after != '' && id >= after) || (method != 'revision' && question_closed(row) != closed)
			|| !question_member(row, person) {
			continue
		}
		page := v.question_view(row, person)!
		if method in ['count', 'actionablePage'] && (field(page, 'canAnswer') != json2.Any(true)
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
	if method == 'count' { return json2.Any(rows.len) }
	if method == 'revision' { return json2.Any(digest(json2.Any(rows))) }
	return json2.Any({
		'rows': json2.Any(rows)
	})
}
