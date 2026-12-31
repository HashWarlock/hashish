module testing

import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field, strings_any }
import json2

fn question_closed(row map[string]json2.Any) bool {
	return field(row, 'outcome') != json2.Any(json2.null)
}

fn question_receipt(row map[string]json2.Any) json2.Any {
	return json2.Any({
		'request': field(row, 'request')
		'status':  if question_closed(row) { field(row, 'outcome') } else { json2.Any('open') }
	})
}

fn (mut v PeopleView) raise_question(actor Actor, workspace string, args map[string]json2.Any) !json2.Any {
	return v.record_question(actor, workspace, args, map[string]json2.Any{})!
}

fn (mut v PeopleView) record_question(actor Actor, workspace string, args map[string]json2.Any, origin map[string]json2.Any) !json2.Any {
	worker := actor.kind == 'worker'
	trusted := actor.kind == 'server'
	at := if trusted { str_field(args, 'workspace') } else { workspace }
	by := if trusted {
		field(args, 'by')
	} else if worker {
		json2.Any({
			'kind':    json2.Any('agent')
			'session': actor.id
		})
	} else {
		directory_party(actor.id)
	}
	source := thing_key(by, false) or { return error('invalid/requestSource') }
	name := str_field(args, 'type')
	if name in [elevation_type, obsolete_role_type] { return error('forbidden/notGiven') }
	if name == mcp_sign_in_type && !worker { return error('forbidden/notGiven') }
	if name == make_request_type && !worker { return error('invalid/requestTypeUnavailable') }
	named := 'to' in args
	if args.keys().any(it !in ['type', 'input', 'why', 'to', 'key', 'lasts']
		&& (!trusted || it !in ['workspace', 'by'])) || !request_text(field(args, 'why'), 0, 4000)
		|| 'input' !in args || (named && field(args, 'to') !is []json2.Any)
		|| ('key' in args && !request_text(field(args, 'key'), 1, 512)) {
		return error('invalid/requestArgs')
	}
	if !v.live_place(at) { return error('invalid/requestPlaceUnavailable') }
	if source.starts_with('person/') && source !in v.docs {
		return error('invalid/requestAskerUnavailable')
	}
	if source.all_before('/') !in ['plugin', 'person', 'agent'] {
		return error('invalid/requestSource')
	}
	if source.starts_with('agent/') && !v.live_request_session(source.all_after('/')) {
		return error('invalid/requestSessionUnavailable')
	}
	action := if trusted { 2 } else { 1 }
	rank := if trusted || worker { 0 } else { v.question_rank(actor.id, at)! }
	if !worker && !contracts.request_authority(action, actor.kind == 'person', trusted, rank, false, false) {
		return error('forbidden/notGiven')
	}
	shape, rule, form := v.question_form(name)!
	if (form.raised_by == 'people' && !source.starts_with('person/'))
		|| (form.raised_by == 'agents' && !source.starts_with('agent/')) {
		return error('forbidden/notGiven')
	}
	lasts := people_time(args['lasts'] or { json2.Any(form.lasts) })!
	if lasts < 1 || lasts > form.lasts || v.now > 9007199254740991 - lasts {
		return error('invalid/requestLifetime')
	}
	key := str_field(args, 'key')
	if key != '' {
		for path, doc in v.docs {
			if !path.starts_with('request/') { continue }
			other := doc.as_map()
			if str_field(other, 'workspace') == at && str_field(other, 'type') == name
				&& str_field(other, 'key') == key && field(other, 'by') == by {
				existing := field(other, 'origin').as_map()
				same := str_field(existing, 'conversation') == str_field(origin, 'conversation')
					&& str_field(existing, 'toolCall') == str_field(origin, 'toolCall')
				if contracts.worker_receipt(true, name == question_type, 'origin' in other, same) {
					return question_receipt(other)
				}
			}
		}
	}
	mut input := field(args, 'input')
	mut target := map[string]json2.Any{}
	if name == make_request_type {
		input = v.make_catalog.target(input)!
		target = input.as_map().clone()
	} else if name == question_type {
		question_input(shape, input) or {
			if worker { return error('invalid/requestInputInvalid') }
			return err
		}
	} else {
		v.accepted_form(name)!.validate_value('input', input) or {
			if worker { return error('invalid/requestInputInvalid') }
			return err
		}
	}
	mut ids := []string{}
	if named {
		for id in field(args, 'to').as_array() {
			if id !is string || ids.len >= 4096 { return error('invalid/requestRecipients') }
			ids << id.str()
		}
	}
	members := v.target_audience(at, named, ids, false, target, name == mcp_sign_in_type)!
	if str_field(rule, 'kind') == 'quorum' && people_time(field(rule, 'needs'))! > members.len {
		return error('invalid/requestQuorum')
	}
	id := v.new_id()!
	expires := v.now + lasts
	mut row := {
		'request':   json2.Any(id)
		'workspace': at
		'type':      name
		'shape':     shape
		'version':   form.version
		'tally':     form.tally
		'rule':      json2.Any(rule)
		'by':        by
		'key':       key
		'input':     input
		'why':       field(args, 'why')
		'raisedAt':  v.now
		'expiresAt': expires
		'members':   strings_any(members)
		'removed':   0
		'replies':   map[string]json2.Any{}
		'outcome':   json2.null
	}
	if worker {
		row['origin'] = origin
		row['dispatch'] = map[string]json2.Any{}
	}
	v.docs['request/' + id] = json2.Any(row)
	v.request_intent = RequestIntent{actor, action, at, id, expires, named, members, target, name == mcp_sign_in_type}
	return question_receipt(row)
}

fn (v &PeopleView) question_name(person string) string {
	doc := v.docs['person/' + person] or { return 'Person' }
	return str_field(doc.as_map(), 'name')
}

fn (v &PeopleView) question_answers(row map[string]json2.Any) []json2.Any {
	replies := field(row, 'replies').as_map()
	mut answers := []json2.Any{}
	for person in question_members(row) {
		response := replies[person] or { continue }
		answers << json2.Any({
			'person': json2.Any(person)
			'name':   v.question_name(person)
			'at':     field(response.as_map(), 'at')
			'answer': field(response.as_map(), 'answer')
		})
	}
	return answers
}

fn (v &PeopleView) settle_question(stored map[string]json2.Any, expired bool) !json2.Any {
	row := v.interpret_request(stored)!
	mut responses := []json2.Any{}
	replies := field(row, 'replies').as_map()
	for person in question_members(row) {
		response := replies[person] or { continue }
		mut entry := response.as_map().clone()
		entry.delete('at')
		entry.delete('version')
		entry['person'] = person
		responses << json2.Any(entry)
	}
	people := field(row, 'members').as_array()
	removed := int(people_time(field(row, 'removed'))!)
	rule := field(row, 'rule').as_map()
	mut decision := json2.Any(json2.null)
	if str_field(rule, 'kind') == 'custom' {
		if !question_closed(row) {
			decl := v.accepted_form(str_field(row, 'type'))!
			raw := decl.decide_custom(encode({
				'addressees': json2.Any(people)
				'responses':  responses
				'expired':    expired
				'removed':    removed
			}))!
			if raw != '' {
				decision = json2.Any({
					'kind':   json2.Any('resolved')
					'result': thing_json(raw)!
				})
			}
		}
	} else if !expired {
		decision = request_resolution(rule, people, removed, responses)!
	}
	if decision == json2.Any(json2.null) {
		if !expired { return decision }
		decision = json2.Any({
			'kind': json2.Any('expired')
		})
	}
	mut outcome := decision.as_map().clone()
	outcome['request'] = field(row, 'request')
	outcome['at'] = v.now
	if str_field(outcome, 'kind') == 'declined' {
		outcome['name'] = v.question_name(str_field(outcome, 'by'))
	} else {
		outcome['answers'] = v.question_answers(row)
	}
	return json2.Any(outcome)
}

fn (v &PeopleView) close_question(id string, why string) json2.Any {
	return json2.Any({
		'request': json2.Any(id)
		'at':      v.now
		'kind':    'closed'
		'why':     why
	})
}

fn (mut v PeopleView) respond_question(actor Actor, id string, method string, args map[string]json2.Any) !json2.Any {
	key := 'request/' + id
	mut row := (v.row(key) or { return error('forbidden/notGiven') }).clone()
	at := str_field(row, 'workspace')
	person := actor.id
	withdraw := method == 'withdraw'
	action := if withdraw { 4 } else { 3 }
	making := str_field(row, 'type') == make_request_type
	if making && (method != 'decline' || v.make_intent == none) {
		return error('forbidden/notGiven')
	}
	if !making && !contracts.request_authority(action, actor.kind == 'person', false, v.question_rank(person, at)!,
		person in question_members(row), question_asker(row, person)) {
		return error('forbidden/notGiven')
	}
	elevation := str_field(row, 'type') == elevation_type
	if (elevation || str_field(row, 'type') == mcp_sign_in_type) && !v.may_reply(row, v.question_rank(person, at)!, person in question_members(row)) {
		return error('forbidden/notGiven')
	}
	if withdraw && args.len != 0 { return error('invalid/requestArgs') }
	if question_closed(row) {
		if withdraw { return field(row, 'outcome') }
		return error('invalid/requestSettled')
	}
	expires := people_time(field(row, 'expiresAt'))!
	if expires <= v.now { return error('invalid/requestExpired') }
	if withdraw {
		row['outcome'] = v.close_question(id, 'withdrawn')
	} else {
		name := str_field(row, 'type')
		v.interpret_request(row)!
		mut version := 1
		if method == 'answer' && args.len == 1 {
			if name in [question_type, elevation_type] {
				question_answer(row, field(args, 'answer'))!
			} else {
				decl := v.accepted_form(name)!
				decl.validate_value('answer', field(args, 'answer'))!
				version = decl.form.version
			}
		} else if method != 'decline' || args.len != int('why' in args)
			|| ('why' in args && !request_text(field(args, 'why'), 0, 4000)) {
			return error('invalid/requestArgs')
		}
		if elevation { v.stage_approval(actor, row, method == 'answer', args)! }
		mut reply := args.clone()
		reply['kind'] = method
		if method == 'answer' { reply['version'] = version }
		reply['at'] = v.now
		mut replies := field(row, 'replies').as_map().clone()
		replies[person] = json2.Any(reply)
		row['replies'] = replies
		row['outcome'] = v.settle_question(row, false)!
	}
	v.docs[key] = json2.Any(row)
	if !elevation && !making {
		v.request_intent = RequestIntent{actor, action, at, id, expires, false, []string{}, map[string]json2.Any{}, false}
	}
	return field(row, 'outcome')
}
