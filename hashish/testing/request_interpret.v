module testing

import hashish.internal.model { encode, field, str_field }
import json2

struct InboxMeter {
mut:
	members int
}

// Construct a transient projection. Keep the original request input,
// frozen rule, historical result and original reply versions in Chord.
// A current reply is already checked on write. The count path needs to
// open other members' replies only for rows predating the active form.
fn (v &PeopleView) interpret_request(row map[string]json2.Any) !map[string]json2.Any {
	mut reads := InboxMeter{}
	return v.interpret_at(row, mut reads)!
}

fn (v &PeopleView) interpret_at(row map[string]json2.Any, mut reads InboxMeter) !map[string]json2.Any {
	name := str_field(row, 'type')
	if name in [question_type, elevation_type, make_request_type] { return row }
	decl := v.accepted_form(name)!
	version := form_version(row)
	mut current := row.clone()
	current['input'] = decl.read_value('input', field(row, 'input'), version)!
	current['rule'] = decl.read_rule(field(row, 'rule').as_map(), version, question_closed(row))!
	current['description'] = decl.describe_validated(field(current, 'input'))!
	if version == decl.form.version { return current }
	mut replies := field(row, 'replies').as_map().clone()
	for person in replies.keys() {
		reads.members++
		mut reply := field(replies, person).as_map().clone()
		if str_field(reply, 'kind') != 'answer' { continue }
		saved := form_version(reply)
		if saved == decl.form.version { continue }
		reply['answer'] = decl.read_value('answer', field(reply, 'answer'), saved)!
		replies[person] = json2.Any(reply)
	}
	current['replies'] = replies
	if question_closed(row) {
		mut outcome := field(row, 'outcome').as_map().clone()
		if str_field(outcome, 'kind') in ['resolved', 'expired'] {
			mut history := []json2.Any{}
			for item in field(outcome, 'answers').as_array() {
				mut entry := item.as_map().clone()
				reply := field(replies, str_field(entry, 'person')).as_map()
				if 'answer' in reply { entry['answer'] = field(reply, 'answer') }
				history << json2.Any(entry)
			}
			outcome['answers'] = history
			current['outcome'] = outcome
		}
	}
	return current
}

struct InboxMembership {
	key      string
	eligible bool
}

// This index contains no answers or capabilities. An outside Chord write
// causes a fresh index build from validated rows. No client can choose
// another person's index key.
fn (v &PeopleView) member_index() map[string][]InboxMembership {
	mut index := map[string][]InboxMembership{}
	for key, data in v.docs {
		if !key.starts_with('request/') { continue }
		row := data.as_map()
		if question_closed(row) { continue }
		members := question_members(row)
		observers := observers_of(row)
		for person in members { index[person] << InboxMembership{key, true} }
		for person in observers { index[person] << InboxMembership{key, false} }
		by := field(row, 'by').as_map()
		asker := str_field(by, 'person')
		if asker != '' && asker !in members && asker !in observers {
			index[asker] << InboxMembership{key, false}
		}
	}
	return index
}

fn observers_of(row map[string]json2.Any) []string {
	if 'observers' !in row { return []string{} }
	return field(row, 'observers').as_array().map(it.str())
}

fn (d &PeopleDirectory) count_inbox(v &PeopleView, person string) !int {
	mut settings := d.settings
	if settings.inbox_head != v.before.revision {
		settings.inbox_index = v.member_index()
		settings.inbox_head = v.before.revision
	}
	mut count := 0
	mut reads := InboxMeter{}
	for membership in settings.inbox_index[person] {
		row := v.row(membership.key)!
		reads.members++
		if !v.inbox_candidate(row, person, membership.eligible)! { continue }
		v.interpret_at(row, mut reads) or { continue }
		count++
	}
	settings.inbox_reads = reads.members
	return count
}
