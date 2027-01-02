module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

// This handle retains the authenticated identity, never a target supplied
// inside the call. A token from a previous server instance cannot rebind it.
@[noinit]
pub struct HeldSessionRequests {
	host   Host
	worker Actor
}

pub fn (h Host) hold_session_requests(header string, session string, ctx context.Context) !HeldSessionRequests {
	if thing_cancelled(ctx) { return error(unavailable) }
	worker := h.authenticate(header) or { return error('forbidden/notGiven') }
	if !contracts.request_worker(worker.kind == 'worker', worker.id == session, session != '') {
		return error('forbidden/notGiven')
	}
	return HeldSessionRequests{h, worker}
}

pub fn (r HeldSessionRequests) call(method string, raw string, ctx context.Context) !string {
	return r.dispatch(method, raw, false, ctx)!
}

fn (r HeldSessionRequests) dispatch(method string, raw string, sign_in bool, ctx context.Context) !string {
	t := r.host.things_store(ctx)!
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	args := thing_args(raw) or { return error('invalid/requestArgs') }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.live() || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	if !host.signed_worker(r.worker) { return error('forbidden/notGiven') }
	session := r.worker.id
	mut v := d.question_snapshot()!
	if method == 'page' { return v.session_request_page(session, args)! }
	if method !in ['raise', 'read', 'withdraw'] { return error('invalid/requestArgs') }
	if method != 'read' && d.settings.request_restore != '' {
		return error('unavailable/restoreInProgress')
	}
	if method == 'raise' {
		if (str_field(args, 'type') == mcp_sign_in_type) != sign_in { return error('forbidden/notGiven') }
		result := v.worker_raise(r.worker, args)!
		v.validate()!
		d.publish(v, ctx)!
		d.expire_due(ctx, false)!
		return encode(result)
	}
	if args.len != 1 || field(args, 'request') !is string { return error('invalid/requestArgs') }
	id := str_field(args, 'request')
	key := 'request/' + id
	mut row := (v.row(key) or { return error('forbidden/notGiven') }).clone()
	if !worker_access(row, session, method == 'withdraw') { return error('forbidden/notGiven') }
	if method == 'read' { return encode(session_request_status(row)) }
	if !question_closed(row) {
		expires := people_time(field(row, 'expiresAt'))!
		if expires <= v.now { return error('invalid/requestExpired') }
		row['outcome'] = v.close_question(id, 'withdrawn')
		v.docs[key] = json2.Any(row)
		v.request_intent = RequestIntent{r.worker, 4, str_field(row, 'workspace'), id, expires, false, []string{}, map[string]json2.Any{}, false}
		v.validate()!
		d.publish(v, ctx)!
	}
	d.expire_due(ctx, false)!
	return encode(worker_status(row))
}

fn worker_access(row map[string]json2.Any, session string, withdrawing bool) bool {
	return contracts.worker_request_access(session != '', request_session(row) == session,
		withdrawing, str_field(row, 'type') == question_type, 'origin' in row)
}

fn request_session(row map[string]json2.Any) string {
	by := field(row, 'by').as_map()
	return if str_field(by, 'kind') == 'agent' { str_field(by, 'session') } else { '' }
}

fn (v &PeopleView) live_request_session(id string) bool {
	return v.live_place(id) && v.row_kind(id) == 'test.session'
}

fn (v &PeopleView) worker_can_ask(worker Actor, at string) !bool {
	if !v.live_request_session(worker.id) || !v.live_place(at) { return false }
	p := v.project_party('agent/' + worker.id)!
	own := roomroles.decide(p.own, p.groups, v.walk(worker.id)!, p.grants)!
	target := roomroles.decide(p.own, p.groups, v.walk(at)!, p.grants)!
	return contracts.worker_ask(worker.kind == 'worker', true, roomroles.ranks.index(own.role),
		roomroles.ranks.index(target.role))
}

fn request_decimal(s string) bool {
	return s.len in 1 .. 17 && s[0] != `0` && s.bytes().all(it.is_digit())
}

fn valid_worker_origin(origin map[string]json2.Any) bool {
	return request_decimal(str_field(origin, 'conversation')) && request_text(field(origin, 'toolCall'), 1, 400)
		&& origin.len == 2 + int('task' in origin) && ('task' !in origin || request_decimal(str_field(origin, 'task')))
}

fn (mut v PeopleView) worker_raise(worker Actor, args map[string]json2.Any) !json2.Any {
	session := worker.id
	at := if 'workspace' in args { str_field(args, 'workspace') } else { session }
	name := str_field(args, 'type')
	if name != elevation_type && !v.worker_can_ask(worker, at)! {
		return error('forbidden/notGiven')
	}
	if name == obsolete_role_type { return error('invalid/args: ask for an elevation') }
	proposal := if name in [question_type, elevation_type, make_request_type] {
		RequestForm{ worker_raise: true }
	} else {
		v.accepted_form(name)!.form
	}
	if !proposal.worker_raise { return error('invalid/requestTypeUnavailable') }
	if proposal.raised_by == 'people' { return error('forbidden/notGiven') }
	invocation := str_field(args, 'invocation')
	mut origin := field(args, 'origin').as_map().clone()
	if args.keys().any(it !in ['type', 'input', 'why', 'workspace', 'to', 'origin', 'invocation'])
		|| field(args, 'origin') !is map[string]json2.Any || !request_decimal(invocation)
		|| origin.len != 2 || !valid_worker_origin(origin) {
		return error('invalid/requestArgs')
	}
	if !proposal.notice { origin['task'] = invocation }
	mut fields := map[string]json2.Any{}
	for k, item in args {
		if k in ['type', 'input', 'why', 'to'] { fields[k] = item }
	}
	fields['key'] = 'worker-ask:' + str_field(origin, 'conversation') + ':' + invocation + ':' + str_field(origin, 'toolCall')
	if name == elevation_type {
		if 'input' !in args { return error('invalid/requestArgs') }
		return v.ask_elevation(worker, at, args, origin, str_field(fields, 'key'))!
	}
	receipt := v.record_question(worker, at, fields, origin)!
	return worker_status(v.row('request/' + str_field(receipt.as_map(), 'request'))!)
}

// Never expose the payload, recipients, workspace, reason or retry state.
fn worker_status(row map[string]json2.Any) json2.Any {
	return json2.Any({
		'request': field(row, 'request')
		'status':  if question_closed(row) {
			field(field(row, 'outcome').as_map(), 'kind')
		} else {
			json2.Any('open')
		}
	})
}

fn session_request_status(row map[string]json2.Any) json2.Any {
	mut status := worker_status(row).as_map().clone()
	for key in ['type', 'raisedAt', 'expiresAt'] { status[key] = field(row, key) }
	if question_closed(row) { status['closedAt'] = field(field(row, 'outcome').as_map(), 'at') }
	return json2.Any(status)
}

struct SessionListing {
	stamp i64
	id    string
}

fn newer_request(a &SessionListing, b &SessionListing) int {
	if a.stamp > b.stamp { return -1 }
	if a.stamp < b.stamp { return 1 }
	if a.id == b.id { return 0 }
	return if a.id > b.id { -1 } else { 1 }
}

fn (v &PeopleView) session_request_page(session string, args map[string]json2.Any) !string {
	size := people_time(field(args, 'limit')) or { return error('invalid/requestArgs') }
	if size < 1 || size > 100 || field(args, 'closed') !is bool || args.len != 2 + int('after' in args) {
		return error('invalid/requestArgs')
	}
	closed := field(args, 'closed') == json2.Any(true)
	prefix := if closed { 'c.' } else { 'o.' }
	mut cursor := i64(0)
	mut last := ''
	if 'after' in args {
		parts := str_field(args, 'after').split('.')
		if parts.len != 3 || parts[0] + '.' != prefix || !request_decimal(parts[1]) || !directory_id(parts[2]) {
			return error('invalid/requestArgs')
		}
		cursor = parts[1].i64()
		last = parts[2]
	}
	mut order := []SessionListing{}
	for key, data in v.docs {
		if !key.starts_with('request/') { continue }
		row := data.as_map()
		if question_closed(row) != closed || !worker_access(row, session, false) { continue }
		id := str_field(row, 'request')
		// Open rows use only the monotone UUIDv7 as in the request index.
		stamp := if closed {
			people_time(field(field(row, 'outcome').as_map(), 'at'))!
		} else {
			i64(1)
		}
		if contracts.session_request_after(stamp, cursor, id < last) {
			order << SessionListing{stamp, id}
		}
	}
	order.sort_with_compare(newer_request)
	mut rows := []json2.Any{}
	for i, item in order {
		if i == int(size) {
			cut := order[i - 1]
			return encode({
				'rows': json2.Any(rows)
				'next': prefix + cut.stamp.str() + '.' + cut.id
			})
		}
		rows << session_request_status(v.row('request/' + item.id)!)
	}
	return encode({
		'rows': json2.Any(rows)
	})
}
