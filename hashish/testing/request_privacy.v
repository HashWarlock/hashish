module testing

import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

fn form_version(row map[string]json2.Any) int {
	if 'version' !in row { return 1 }
	n := people_time(field(row, 'version')) or { return 0 }
	if n > 2147483647 { return 0 }
	return int(n)
}

fn form_action(old map[string]json2.Any, incoming RequestDeclaration) int {
	previous := if old.len == 0 { 0 } else { form_version(old) }
	same := str_field(old, 'fingerprint') == incoming.fingerprint && str_field(old, 'digest') == incoming.digest
	return contracts.form_registration(previous, incoming.form.version, same, incoming.form.migrate != none)
}

// The declaration must be accepted before examining or adapting any old
// values. An incompatible schema never gets access to a saved value.
fn (decl RequestDeclaration) read_value(kind string, value json2.Any, saved int) !json2.Any {
	adapter := decl.form.adapter(kind)
	mode := contracts.form_read(saved, decl.form.version, true, adapter != none)
	mut current := value
	if mode == 0 { return error('invalid/requestNotReadable') }
	if mode == 2 {
		convert := adapter or { return error('invalid/requestNotReadable') }
		current = thing_json(convert(encode(value), saved)!)!
	}
	decl.validate_value(kind, current)!
	return current
}

fn (decl RequestDeclaration) read_rule(stored map[string]json2.Any, saved int, closed bool) !map[string]json2.Any {
	kind := str_field(stored, 'kind')
	custom := kind == 'custom'
	majority := kind == 'majority'
	translated := saved != decl.form.version
	mut name := str_field(stored, 'field')
	if translated && majority {
		if migration := decl.form.migrate {
			if convert := migration.majority_field { name = convert(name, saved)! }
		}
	}
	current := thing_args(decl.form.rule)!
	matches := name != '' && str_field(current, 'kind') == 'majority' && str_field(current, 'field') == name
	if !contracts.form_rule(closed, custom, decl.form.decide != none, majority, translated, matches) {
		return error('invalid/requestNotReadable')
	}
	mut fresh := stored.clone()
	if majority { fresh['field'] = name }
	return fresh
}

fn frozen_tally(row map[string]json2.Any) int {
	if 'tally' !in row { return 1 }
	return ['always', 'after-answer', 'when-closed'].index(str_field(row, 'tally')) + 1
}

fn visible_tally(row map[string]json2.Any, person string, answered bool) bool {
	return contracts.inbox_tally(frozen_tally(row), question_asker(row, person),
		person in question_members(row), answered, question_closed(row))
}

fn (v &PeopleView) inbox_candidate(row map[string]json2.Any, person string, eligible bool) !bool {
	replied := person in field(row, 'replies').as_map()
	closed := question_closed(row)
	if !eligible || replied || closed { return false }
	due := people_time(field(row, 'expiresAt'))!
	rank := v.question_rank(person, str_field(row, 'workspace'))!
	allowed := contracts.request_authority(3, true, false, rank, true, false)
	return contracts.inbox_action(eligible, replied, closed, v.now, due, allowed, true)
}

// The workspace where a person may answer is independent of the
// transcript that a request links to. Always resolve both from this turn.
fn (v &PeopleView) inbox_transcript(row map[string]json2.Any, person string) !bool {
	session := str_field(field(row, 'by').as_map(), 'session')
	item := str_field(row, 'transcript')
	if !v.live_place(session) || item == '' || !v.available_item(session, item) { return false }
	viewer := v.roles_for(person)!
	return contracts.inbox_link(v.question_rank(person, session)! > 0, 'thing/' + item in v.docs,
		v.item_home(item) == session, v.on_item(viewer, session, item)!.role != 'none')
}

fn redacted_outcome(value json2.Any) json2.Any {
	if value !is map[string]json2.Any { return json2.Any(json2.null) }
	row := value.as_map()
	mut result := {
		'kind':    field(row, 'kind')
		'request': field(row, 'request')
		'at':      field(row, 'at')
	}
	if str_field(row, 'kind') == 'closed' { result['why'] = field(row, 'why') }
	return json2.Any(result)
}
