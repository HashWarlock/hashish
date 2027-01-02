module testing

import hashish.internal.model { field, str_field, strings_any }
import json2

fn (mut v PeopleView) close_archived_requests() ! {
	for key in v.docs.keys() {
		if !key.starts_with('request/') { continue }
		mut row := v.row(key)!.clone()
		if !question_closed(row) && request_session(row) != '' && !v.live_place(request_session(row)) {
			row['outcome'] = v.close_question(str_field(row, 'request'), 'asker-gone')
			v.docs[key] = json2.Any(row)
		} else if !question_closed(row) && !v.live_place(str_field(row, 'workspace')) {
			row['outcome'] = v.close_question(str_field(row, 'request'), 'place-gone')
			v.docs[key] = json2.Any(row)
		}
	}
}

// Remove the entire departing batch before re-evaluating the rule.
// The original majority denominator includes people removed earlier.
fn (mut v PeopleView) retire_recipients() ! {
	for key in v.docs.keys() {
		if !key.starts_with('request/') { continue }
		mut row := v.row(key)!.clone()
		members := question_members(row)
		kept := members.filter(it !in v.retired)
		asker_gone := str_field(field(row, 'by').as_map(), 'person') in v.retired
		observers := observers_of(row)
		surviving := observers.filter(it !in v.retired)
		if kept.len == members.len && !asker_gone && observers.len == surviving.len { continue }
		if 'observers' in row { row['observers'] = strings_any(surviving) }
		mut replies := field(row, 'replies').as_map().clone()
		for id in v.retired { replies.delete(id) }
		row['replies'] = replies
		row['members'] = strings_any(kept)
		row['removed'] = people_time(field(row, 'removed'))! + members.len - kept.len
		if question_closed(row) {
			mut outcome := field(row, 'outcome').as_map().clone()
			if 'answers' in outcome {
				outcome['answers'] = field(outcome, 'answers').as_array().filter(str_field(it.as_map(), 'person') !in v.retired)
			} else if str_field(outcome, 'by') in v.retired {
				outcome['by'] = ''
				outcome.delete('name')
				outcome.delete('why')
			}
			row['outcome'] = outcome
		} else if asker_gone {
			row['outcome'] = v.close_question(str_field(row, 'request'), 'asker-gone')
		} else if str_field(field(row, 'rule').as_map(), 'kind') != 'first' && v.question_available(row)
			&& people_time(field(row, 'expiresAt'))! > v.now {
			row['outcome'] = v.settle_question(row, false) or { json2.Any(json2.null) }
		}
		v.docs[key] = json2.Any(row)
	}
}

fn (mut v PeopleView) sweep_questions() !int {
	mut count := 0
	for key in v.docs.keys() {
		if !key.starts_with('request/') { continue }
		mut row := v.row(key)!.clone()
		if question_closed(row) || people_time(field(row, 'expiresAt'))! > v.now { continue }
		row['outcome'] = v.settle_question(row, true) or {
			// A failed custom decision cannot keep a request alive forever.
			json2.Any({
				'request': field(row, 'request')
				'kind':    'expired'
				'at':      v.now
				'answers': v.question_answers(row)
			})
		}
		v.docs[key] = json2.Any(row)
		count++
		if count == 128 { break }
	}
	return count
}

fn (mut v PeopleView) validate_question(key string, row map[string]json2.Any) ! {
	id := str_field(row, 'request')
	name := str_field(row, 'type')
	shape := str_field(row, 'shape')
	at := str_field(row, 'workspace')
	source := thing_key(field(row, 'by'), false)!
	raised := people_time(field(row, 'raisedAt'))!
	expires := people_time(field(row, 'expiresAt'))!
	removed := people_time(field(row, 'removed'))!
	if row.len != 15 + int('version' in row) + int('tally' in row) + int('observers' in row) +
		int('conversation' in row) + int('transcript' in row) + int('attempts' in row) + int('copies' in row) + int('origin' in row) + int('dispatch' in row) || key != 'request/' + id || !directory_id(id) || !v.known(at)
		|| name.len > 256 || !name.contains('.') || form_version(row) < 1 || frozen_tally(row) == 0
		|| (name == make_request_type) != (shape == 'make')
		|| (name == question_type) != (shape == 'question') || (name == elevation_type) != (shape == 'elevation')
		|| (name == elevation_type) != ('attempts' in row || 'copies' in row)
		|| !request_text(field(row, 'key'), 0, 512) || !request_text(field(row, 'why'), 0, 4000)
		|| field(row, 'members') !is []json2.Any || field(row, 'replies') !is map[string]json2.Any
		|| 'outcome' !in row || source.all_before('/') !in ['plugin', 'person', 'agent']
		|| raised <= 0 || expires <= raised || expires - raised > i64(7776000000) || removed > 4096
		|| (!question_closed(row) && (!v.live_place(at) || (source.starts_with('person/') && source !in v.docs))) {
		return error(unavailable)
	}
	if name == make_request_type { validate_make_request(row)! }
	if name == elevation_type { validate_ask(row)! }
	if shape != 'declared' { question_input(shape, field(row, 'input'))! }
	if 'origin' in row || 'dispatch' in row { validate_dispatch(row)! }
	if source.starts_with('agent/') && (!directory_id(source.all_after('/')) || !v.known(source.all_after('/'))
		|| (!question_closed(row) && !v.live_request_session(source.all_after('/')))) {
		return error(unavailable)
	}
	if source.starts_with('agent/') && ('conversation' in row || 'transcript' in row) {
		link := field(row, 'conversation').as_map()
		session := source.all_after('/')
		if !directory_id(session) || str_field(link, 'session') != session || str_field(link, 'key') == ''
			|| link.keys().any(it !in ['session', 'key', 'entry', 'toolCall', 'ancestors'])
			|| !directory_id(str_field(row, 'transcript')) {
			return error(unavailable)
		}
	} else if 'conversation' in row || 'transcript' in row {
		return error(unavailable)
	}
	rule := field(row, 'rule').as_map()
	if str_field(rule, 'kind') == 'custom' {
		if rule.len != 1 { return error(unavailable) }
	} else {
		request_resolution(rule, [], 0, [])!
	}
	if shape == 'question' && str_field(rule, 'kind') != 'first' { return error(unavailable) }
	members := question_members(row)
	observers := observers_of(row)
	if 'observers' in row && field(row, 'observers') !is []json2.Any { return error(unavailable) }
	for i, person in observers {
		if 'person/' + person !in v.docs || person in members || (i > 0 && observers[i - 1] >= person) {
			return error(unavailable)
		}
	}
	if members.len + removed + observers.len < 1 || members.len + removed > 4096 {
		return error(unavailable)
	}
	for i, person in members {
		if 'person/' + person !in v.docs || (i > 0 && members[i - 1] >= person) {
			return error(unavailable)
		}
	}
	for person, data in field(row, 'replies').as_map() {
		reply := data.as_map()
		stamp := people_time(field(reply, 'at'))!
		if person !in members || stamp < raised || stamp >= expires { return error(unavailable) }
		if str_field(reply, 'kind') == 'answer' {
			if reply.len != 3 + int('version' in reply) || form_version(reply) < 1 || 'answer' !in reply {
				return error(unavailable)
			}
			if shape != 'declared' { question_answer(row, field(reply, 'answer'))! }
		} else if str_field(reply, 'kind') != 'decline' || reply.len != 2 + int('why' in reply)
			|| ('why' in reply && !request_text(field(reply, 'why'), 0, 4000)) {
			return error(unavailable)
		}
	}
	if question_closed(row) {
		outcome := field(row, 'outcome').as_map()
		stamp := people_time(field(outcome, 'at'))!
		if str_field(outcome, 'request') != id || stamp < raised { return error(unavailable) }
		match str_field(outcome, 'kind') {
			'resolved', 'expired' {
				settled := str_field(outcome, 'kind') == 'resolved'
				if outcome.len != 4 + int(settled) || ('result' in outcome) != settled
					|| (!settled && stamp < expires) || field(outcome, 'answers') !is []json2.Any
					|| field(outcome, 'answers').as_array().len != field(row, 'replies').as_map().len {
					return error(unavailable)
				}
				for entry in field(outcome, 'answers').as_array() {
					answer := entry.as_map()
					reply := field(row, 'replies').as_map()[str_field(answer, 'person')] or { return error(unavailable) }
					if answer.len != 4 || !directory_name(str_field(answer, 'name'))
						|| field(answer, 'at') != field(reply.as_map(), 'at')
						|| (shape != 'declared' && field(answer, 'answer') != field(reply.as_map(), 'answer')) {
						return error(unavailable)
					}
				}
			}
			'declined' {
				by := str_field(outcome, 'by')
				if field(outcome, 'by') !is string || (by != '' && by !in members)
					|| outcome.len != 4 + int('name' in outcome) + int('why' in outcome)
					|| ('why' in outcome && !request_text(field(outcome, 'why'), 0, 4000)) {
					return error(unavailable)
				}
			}
			'closed' {
				if outcome.len != 4 || str_field(outcome, 'why') !in ['withdrawn', 'place-gone',
					'asker-gone'] {
					return error(unavailable)
				}
			}
			else { return error(unavailable) }
		}
	}
	if id > v.last { v.last = id }
}
