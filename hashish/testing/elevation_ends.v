module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

const end_prefix = 'elevation-end/'
const choose_end_main = '{"kind":"main"}'

// Record the end and remove the overlay in one revision. Keep the name
// before the workspace is cut. Resolve the revoker's name only on send.
fn (mut v PeopleView) tell_end(row map[string]json2.Any, caller Actor, removed bool, expired bool, departing bool) ! {
	party := field(row, 'party').as_map()
	session := str_field(party, 'session')
	drop := caller.kind == 'worker' && caller.id == session
	kind := contracts.elevation_notice(str_field(party, 'kind') == 'agent',
		!departing && v.live_request_session(session), drop, removed, expired)
	if kind == 0 { return }
	id := v.new_id()!
	at := str_field(row, 'at')
	v.docs[end_prefix + id] = json2.Any({
		'id':           json2.Any(id)
		'session':      session
		'at':           at
		'place':        v.workspace_name(at)
		'why':          ['', 'removed', 'expired', 'taken-back'][kind]
		'by':           if kind == 3 && caller.kind == 'person' { caller.id } else { '' }
		'conversation': ''
	})
}

fn (mut v PeopleView) validate_end(key string, row map[string]json2.Any) ! {
	id := str_field(row, 'id')
	by := str_field(row, 'by')
	why := str_field(row, 'why')
	conv := str_field(row, 'conversation')
	if key != end_prefix + id || !directory_id(id) || row.len != 7 || row.values().any(it !is string)
		|| !v.known(str_field(row, 'session')) || !directory_id(str_field(row, 'session'))
		|| !request_text(field(row, 'place'), 0, 4096) || !label(str_field(row, 'at'))
		|| why !in ['expired', 'removed', 'taken-back'] || (by != '' && (!directory_id(by) || why != 'taken-back'))
		|| (conv != '' && !request_decimal(conv)) {
		return error(unavailable)
	}
	if id > v.last { v.last = id }
}

fn end_ref(row map[string]json2.Any) RequestDelivery {
	id := str_field(row, 'id')
	session := str_field(row, 'session')
	return RequestDelivery{ key: 'elevation:' + session + ':' + id, session: session, request: id }
}

fn (v &PeopleView) end_payload(job RequestDelivery) !string {
	row := v.row(end_prefix + job.request) or { return '' }
	if end_ref(row) != job || !v.live_request_session(job.session) { return '' }
	conv := str_field(row, 'conversation')
	if contracts.elevation_route(true, conv != '', false, false) == 1 { return choose_end_main }
	why := str_field(row, 'why')
	name := str_field(row, 'place')
	place := if name == '' { 'a place' } else { name }
	by := str_field(row, 'by')
	mut body := {
		'kind':         json2.Any('elevation')
		'id':           'elevation:' + job.request
		'conversation': conv
		'place':        place
		'why':          why
	}
	mut how := match why {
		'expired' { 'its time ran out' }
		'removed' { 'the place was removed' }
		else { 'taken back' }
	}
	if by != '' {
		person := if 'person/' + by in v.docs { v.question_name(by) } else { 'a person' }
		body['by'] = person
		how += ' by ' + person
	}
	body['text'] = 'Your Admin at ' + place + ' (' + str_field(row, 'at') + ') ended: ' + how + '. pi__things__workspace__ask_elevation asks for it again if you still need it.'
	return encode(body)
}

fn (d &PeopleDirectory) select_main(job RequestDelivery, choice string, ctx context.Context) !string {
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || !d.settings.request_sending[job.key] || d.settings.request_restore != '' {
		return ''
	}
	result := thing_args(choice)!
	conv := str_field(result, 'conversation')
	if result.len != 2 || str_field(result, 'kind') != 'main' || !request_decimal(conv) {
		return ''
	}
	mut v := d.question_snapshot()!
	key := end_prefix + job.request
	mut row := v.row(key)!.clone()
	if end_ref(row) != job || !v.live_request_session(job.session) { return '' }
	if str_field(row, 'conversation') == '' {
		row['conversation'] = conv
		v.docs[key] = json2.Any(row)
		v.validate()!
		d.publish(v, ctx)!
	}
	return v.end_payload(job)!
}

fn (mut v PeopleView) acknowledge_end(job RequestDelivery, reply string) !bool {
	key := end_prefix + job.request
	row := v.row(key) or { return false }
	if end_ref(row) != job { return false }
	answer := thing_args(reply) or { return false }
	if !valid_bridge_result(answer) { return false }
	gone := str_field(answer, 'kind') == 'gone'
	if contracts.elevation_route(true, str_field(row, 'conversation') != '', gone, !gone) != 3 {
		return false
	}
	v.docs.delete(key)
	return true
}

// Invalidate authorization when a grant appears or disappears. Changing
// only its deadline reschedules the timer without waking every reader.
fn request_access_changed(previous map[string]json2.Any, put map[string]json2.Any, remove []string) bool {
	for key in put.keys() {
		if key.starts_with('elevation/') {
			if contracts.elevation_access_change(key in previous, true) { return true }
		} else if key.all_before('/') in ['person', 'group', 'member', 'workspace', 'archive',
			'private', 'role', 'removed'] {
			return true
		}
	}
	for key in remove {
		if key.all_before('/') in ['person', 'group', 'member', 'workspace', 'archive', 'private',
			'role', 'removed', 'elevation'] {
			return true
		}
	}
	return false
}

pub fn (t TestThings) request_access_revision(ctx context.Context) !int {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	return d.settings.ask_head
}
