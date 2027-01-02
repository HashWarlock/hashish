module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import json2

// The durable request is the outbox. Its origin creates the first job.
// Its outcome creates the second in the same commit. Only acknowledgments
// and constant failure codes need extra storage, never a copied payload.
@[noinit]
pub struct RequestDelivery {
pub:
	key        string
	session    string
	request    string
	settlement bool
	failure    string
}

pub type RequestRoute = fn (session string, payload string, ctx context.Context) !string

const reply_failed = 'Question reply placement failed'
const wake_failed = 'request wake placement failed'
const placement_failed = 'request placement failed'

fn delivery_field(last bool) string {
	return if last { 'reply' } else { 'card' }
}

fn delivery_status(row map[string]json2.Any, last bool) string {
	if 'origin' !in row { return '' }
	saved := field(row, 'dispatch').as_map()
	status := str_field(field(saved, delivery_field(last)).as_map(), 'state')
	if status in ['gone', 'delivered'] { return status }
	outcome := field(row, 'outcome').as_map()
	departed := str_field(outcome, 'kind') == 'closed' && str_field(outcome, 'why') == 'asker-gone'
	if !contracts.request_pending('origin' in row, last, question_closed(row), departed) {
		return ''
	}
	return 'pending'
}

fn valid_bridge_result(result map[string]json2.Any) bool {
	if str_field(result, 'kind') == 'gone' { return result.len == 1 }
	if str_field(result, 'kind') != 'delivered' || result.len != 2 + int('ancestors' in result)
		|| !request_text(field(result, 'entry'), 0, 4096) {
		return false
	}
	if ancestors := result['ancestors'] {
		if ancestors !is []json2.Any || ancestors.as_array().len > 128
			|| ancestors.as_array().any(!request_text(it, 0, 4096)) {
			return false
		}
	}
	return true
}

fn validate_dispatch(row map[string]json2.Any) ! {
	origin := field(row, 'origin').as_map()
	if request_session(row) == '' || field(row, 'origin') !is map[string]json2.Any || !valid_worker_origin(origin)
		|| field(row, 'dispatch') !is map[string]json2.Any || 'transcript' in row || 'conversation' in row
		|| (str_field(row, 'type') == question_type && 'task' in origin) {
		return error(unavailable)
	}
	key := str_field(row, 'key')
	prefix := 'worker-ask:' + str_field(origin, 'conversation') + ':'
	if !key.starts_with(prefix) { return error(unavailable) }
	invocation := key[prefix.len..].all_before(':')
	if !request_decimal(invocation) || key != prefix + invocation + ':' + str_field(origin, 'toolCall')
		|| ('task' in origin && str_field(origin, 'task') != invocation) {
		return error(unavailable)
	}
	for name, data in field(row, 'dispatch').as_map() {
		if name !in ['card', 'reply'] || data !is map[string]json2.Any || (name == 'reply' && !question_closed(row)) {
			return error(unavailable)
		}
		record := data.as_map()
		state := str_field(record, 'state')
		if state == 'pending' {
			if record.len != 2 || str_field(record, 'failure') !in [reply_failed, wake_failed,
				placement_failed] {
				return error(unavailable)
			}
		} else if name == 'card' && state == 'delivered' {
			mut check := {
				'kind': json2.Any(state)
			}
			for k, value in record {
				if k == 'kind' { return error(unavailable) }
				if k != 'state' { check[k] = value }
			}
			if !valid_bridge_result(check) { return error(unavailable) }
		} else if record.len != 1 || state !in ['delivered', 'gone'] {
			return error(unavailable)
		}
	}
}

fn delivery_ref(row map[string]json2.Any, last bool) ?RequestDelivery {
	if delivery_status(row, last) != 'pending' { return none }
	question := str_field(row, 'type') == question_type
	id := str_field(row, 'request')
	kind := if question {
		if last { 'settled' } else { 'raised' }
	} else if last {
		'notice'
	} else {
		'card'
	}
	suffix := if question {
		''
	} else {
		':' + str_field(field(row, 'origin').as_map(), 'conversation')
	}
	dispatch := field(row, 'dispatch').as_map()
	return RequestDelivery{
		key:        kind + ':' + id + suffix
		session:    request_session(row)
		request:    id
		settlement: last
		failure:    str_field(field(dispatch, delivery_field(last)).as_map(), 'failure')
	}
}

// Reconstruct a payload only for the matching, live reference immediately
// before calling a trusted bridge. Neither the caller nor a saved retry
// can supply an answer, a destination, a status, or the task to wake.
fn (v &PeopleView) materialize_delivery(job RequestDelivery) !string {
	if job.key.starts_with('elevation:') { return v.end_payload(job)! }
	stored := v.row('request/' + job.request) or { return '' }
	row := at_conversation(stored, job.key.all_after_last(':'))
	current := delivery_ref(row, job.settlement) or { return '' }
	if current.key != job.key || current.session != job.session { return '' }
	origin := field(row, 'origin').as_map()
	outcome := field(row, 'outcome').as_map()
	resolved := str_field(outcome, 'kind') == 'resolved'
	question := str_field(row, 'type') == question_type
	mut checked := false
	if question && resolved && job.settlement {
		checked = true
		question_answer(row, field(outcome, 'result')) or { checked = false }
	}
	mode := contracts.request_payload(delivery_status(row, job.settlement) == 'pending',
		v.live_request_session(job.session), job.settlement, question, 'task' in origin, resolved, checked)
	if mode == 0 { return '' }
	mut body := {
		'kind':         json2.Any(job.key.all_before(':'))
		'request':      field(row, 'request')
		'conversation': field(origin, 'conversation')
	}
	if question || !job.settlement { body['toolCall'] = field(origin, 'toolCall') }
	if job.settlement { body['status'] = field(outcome, 'kind') }
	if mode == 2 { body['answer'] = field(outcome, 'result') }
	if mode in [3, 4] {
		body['kind'] = 'wake'
		body['task'] = field(origin, 'task')
		if mode == 4 { body['result'] = field(outcome, 'result') }
	}
	return encode(body)
}

fn (mut v PeopleView) acknowledge_delivery(job RequestDelivery, reply string) !bool {
	key := 'request/' + job.request
	if job.key.starts_with('elevation:') { return v.acknowledge_end(job, reply)! }
	mut stored := (v.row(key) or { return false }).clone()
	conv := job.key.all_after_last(':')
	row := at_conversation(stored, conv)
	current := delivery_ref(row, job.settlement) or { return false }
	same := current.key == job.key && current.session == job.session && v.live_request_session(job.session)
	result := thing_args(reply) or { map[string]json2.Any{} }
	next := contracts.request_ack(1, same, valid_bridge_result(result), str_field(result, 'kind') == 'gone')
	if !same { return false }
	mut record := {
		'state': json2.Any(['', 'pending', 'delivered', 'gone'][next])
	}
	if next == 1 {
		record['failure'] = if job.settlement && str_field(row, 'type') == question_type {
			reply_failed
		} else if job.settlement && 'task' in field(row, 'origin').as_map() {
			wake_failed
		} else {
			placement_failed
		}
	}
	if next == 2 && !job.settlement {
		record['entry'] = field(result, 'entry')
		if 'ancestors' in result { record['ancestors'] = field(result, 'ancestors') }
	}
	mut state := field(row, 'dispatch').as_map().clone()
	state[delivery_field(job.settlement)] = json2.Any(record)
	if 'copies' in stored && conv in field(stored, 'copies').as_map() {
		mut copies := field(stored, 'copies').as_map().clone()
		mut one := field(copies, conv).as_map().clone()
		one['dispatch'] = state
		copies[conv] = json2.Any(one)
		stored['copies'] = copies
	} else {
		stored['dispatch'] = state
	}
	v.docs[key] = json2.Any(stored)
	return next != 1
}

// Only a trusted server has TestThings. Returning a reference grants no
// right to route a stale or removed request. The bridge must deduplicate
// by key if it commits externally before acknowledging.
pub fn (t TestThings) pending_request_deliveries(ctx context.Context) ![]RequestDelivery {
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	v := d.question_snapshot()!
	mut jobs := []RequestDelivery{}
	for k in sorted_keys(v.docs.keys()) {
		if k.starts_with(end_prefix) {
			end := v.row(k)!
			if v.live_request_session(str_field(end, 'session')) { jobs << end_ref(end) }
			continue
		}
		if !k.starts_with('request/') { continue }
		row := v.row(k)!
		if 'origin' !in row || !v.live_request_session(request_session(row)) { continue }
		for last in [false, true] {
			if job := delivery_ref(row, last) { jobs << job }
			if 'copies' in row {
				for conv in sorted_keys(field(row, 'copies').as_map().keys()) {
					if job := delivery_ref(at_conversation(row, conv), last) { jobs << job }
				}
			}
		}
	}
	return jobs
}

fn (d &PeopleDirectory) delivery_live(ctx context.Context) bool {
	return !d.registry.closed && d.host.live() && d.host.tree.intact() && !thing_cancelled(ctx)
}

fn (d &PeopleDirectory) claim_delivery(job RequestDelivery, ctx context.Context) !string {
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut settings := d.settings
	if settings.request_restore != '' || job.key in settings.request_sending { return '' }
	v := d.question_snapshot()!
	raw := v.materialize_delivery(job)!
	if raw != '' { settings.request_sending[job.key] = true }
	return raw
}

pub fn (t TestThings) deliver_request(job RequestDelivery, route RequestRoute, ctx context.Context) !bool {
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	payload := d.claim_delivery(job, ctx)!
	if payload == '' { return false }
	// External work must not run under the directory lock. Concurrent
	// settlement can therefore finish while the first entry is delayed.
	mut reply := route(job.session, payload, ctx) or { '' }
	if payload == choose_end_main {
		choice := thing_args(reply) or { map[string]json2.Any{} }
		if str_field(choice, 'kind') != 'gone' {
			// A main lookup is never an acknowledgment, even if the
			// route returns a malformed reply claiming delivery.
			body := d.select_main(job, reply, ctx) or { '' }
			reply = if body != '' { route(job.session, body, ctx) or { '' } } else { '' }
		}
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	mut settings := d.settings
	retained := settings.request_sending[job.key]
	settings.request_sending.delete(job.key)
	if !retained || !d.delivery_live(ctx) || settings.request_restore != '' { return false }
	mut v := d.question_snapshot()!
	done := v.acknowledge_delivery(job, reply)!
	v.validate()!
	d.publish(v, ctx)!
	return done
}
