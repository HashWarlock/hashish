module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field, strings_any }
import hashish.internal.roomroles
import json2

pub const elevation_type = 'pi.things.elevation'
const obsolete_role_type = 'pi.things.role'
const approval_prefix = 'approval/'

// Staged mutations carry their preconditions to the single Chord writer.
// In particular, granting Admin cannot be used to authorize itself.
struct ElevationIntent {
	actor   Actor
	at      string
	request string
	expires i64
	reason  int
	members []string
	chosen  string
	until   i64
}

fn (v &PeopleView) elevation_path(session string, asked string) bool {
	return v.live_request_session(session) && v.live_place(asked) && v.below(session, asked)
}

fn (v &PeopleView) ask_authority(session string, reason int, explicit bool) ! {
	if !v.live_request_session(session) { return error('forbidden/notGiven') }
	p := v.project_party('agent/' + session)!
	own := roomroles.decide(p.own, p.groups, v.walk(session)!, p.grants)!
	rank := roomroles.ranks.index(own.role)
	if !contracts.elevation_ask(true, true, rank, explicit, reason) {
		if rank < 2 { return error('forbidden/notGiven') }
		return error('invalid/args')
	}
}

fn (v &PeopleView) check_approval(op ElevationIntent) ! {
	row := v.row('request/' + op.request)!
	grant := op.chosen != ''
	rank := v.question_rank(op.actor.id, op.at)!
	session := request_session(row)
	path := v.elevation_path(session, op.at)
	narrower := grant && v.elevation_path(session, op.chosen) && v.below(op.chosen, op.at)
	share := grant && v.question_rank(op.actor.id, op.chosen)! == 4
	if question_closed(row) || str_field(row, 'type') != elevation_type
		|| str_field(row, 'workspace') != op.at || people_time(field(row, 'expiresAt'))! != op.expires {
		return error('invalid/requestSettled')
	}
	if !contracts.elevation_commit(op.actor.id in question_members(row), rank, v.now, op.expires, grant, share, path, narrower, op.until) {
		if v.now >= op.expires { return error('invalid/requestExpired') }
		if rank != 4 || op.actor.id !in question_members(row) || (grant && !share) {
			return error('forbidden/notGiven')
		}
		if op.until != 0 && op.until <= v.now { return error('invalid/elevationEnded') }
		return error('invalid/args')
	}
}

fn (d &PeopleDirectory) elevation_boundary(op ElevationIntent, v &PeopleView, opened i64) ! {
	if v.now < opened { return error(unavailable) }
	if op.actor.kind == 'worker' {
		if !d.host.signed_worker(op.actor) || !v.elevation_path(op.actor.id, op.at) {
			return error('forbidden/notGiven')
		}
		v.ask_authority(op.actor.id, op.reason, false)!
		if v.now >= op.expires { return error('invalid/requestExpired') }
		if op.members.len > 0 && v.request_audience(op.at, false, [], true)! != op.members {
			return error('forbidden/notGiven')
		}
		return
	}
	if !d.host.signed_person(op.actor) { return error('forbidden/notGiven') }
	v.check_approval(op)!
}

fn (v &PeopleView) renewal(session string) !json2.Any {
	row := v.row(approval_prefix + session) or { return json2.Any(map[string]json2.Any{}) }
	return json2.Any({
		'renewal': json2.Any({
			'workspace': field(row, 'workspace')
			'lasted':    field(row, 'lasted')
		})
	})
}

fn (v &PeopleView) elevation_input_for(input json2.Any, person string) !json2.Any {
	prior := field(input.as_map(), 'renewal').as_map()
	at := str_field(prior, 'workspace')
	if at == '' || contracts.elevation_visible(true, true, v.question_rank(person, at)! == 4) {
		return input
	}
	return json2.Any({
		'renewal': json2.Any({
			'lasted': field(prior, 'lasted')
		})
	})
}

fn (v &PeopleView) show_request_tally(row map[string]json2.Any, person string, answered bool) !bool {
	eligible := visible_tally(row, person, answered)
	outcome := field(row, 'outcome').as_map()
	if str_field(row, 'type') != elevation_type || str_field(outcome, 'kind') != 'resolved' {
		return eligible
	}
	at := str_field(field(outcome, 'result').as_map(), 'workspace')
	return contracts.elevation_visible(eligible, true, v.question_rank(person, at)! == 4)
}

fn (v &PeopleView) may_reply(row map[string]json2.Any, rank int, member bool) bool {
	if str_field(row, 'type') == make_request_type {
		return v.may_answer(row, rank, member)
	}
	if str_field(row, 'type') == mcp_sign_in_type {
		return member && contracts.mcp_request_rank(rank) != 0
	}
	if str_field(row, 'type') == elevation_type { return contracts.elevation_respond(member, rank) }
	return contracts.request_authority(3, true, false, rank, member, false)
}

// Keep a separate receipt for each invocation. Two conversations may join
// one outstanding request but they never share an acknowledgment.
fn (mut v PeopleView) ask_elevation(worker Actor, at string, args map[string]json2.Any, origin map[string]json2.Any, attempt string) !json2.Any {
	reason := str_field(args, 'why')
	v.ask_authority(worker.id, reason.runes().len, 'to' in args)!
	if !request_text(field(args, 'why'), 1, 500) { return error('invalid/args') }
	mut pending := ''
	mut due := i64(0)
	for key, data in v.docs {
		if !key.starts_with('request/') { continue }
		row := data.as_map()
		if str_field(row, 'type') != elevation_type || request_session(row) != worker.id || str_field(row, 'workspace') != at {
			continue
		}
		exact := attempt in field(row, 'attempts').as_map()
		if contracts.elevation_attempt(exact, false, false, false) == 1 {
			return worker_status(row)
		}
		if !question_closed(row) {
			if pending != '' { return error(unavailable) }
			pending = key
			due = people_time(field(row, 'expiresAt'))!
		}
	}
	decision := contracts.elevation_attempt(false, v.elevation_path(worker.id, at), pending != '', due <= v.now)
	if decision == 0 { return error('invalid/args') }
	if decision == 2 {
		mut row := v.row(pending)!.clone()
		mut attempts := field(row, 'attempts').as_map().clone()
		if attempts.len >= 4096 { return error(unavailable) }
		conv := str_field(origin, 'conversation')
		attempts[attempt] = conv
		row['attempts'] = attempts
		mut copies := field(row, 'copies').as_map().clone()
		if conv != str_field(field(row, 'origin').as_map(), 'conversation') && conv !in copies {
			copies[conv] = json2.Any({
				'origin':   json2.Any(origin)
				'key':      attempt
				'dispatch': map[string]json2.Any{}
			})
			row['copies'] = copies
		}
		v.docs[pending] = json2.Any(row)
		v.elevation_intent = ElevationIntent{ actor: worker, at: at, request: str_field(row, 'request'), expires: due, reason: reason.runes().len }
		return worker_status(row)
	}
	if decision == 4 {
		mut old := v.row(pending)!.clone()
		old['outcome'] = v.settle_question(old, true)!
		v.docs[pending] = json2.Any(old)
	}
	if v.now > 9007199254740991 - question_duration { return error('invalid/requestLifetime') }
	members := v.request_audience(at, false, [], true)!
	id := v.new_id()!
	expires := v.now + question_duration
	row := {
		'request':   json2.Any(id)
		'workspace': at
		'type':      elevation_type
		'shape':     'elevation'
		'version':   1
		'tally':     'always'
		'rule':      {
			'kind': json2.Any('first')
		}
		'by':        {
			'kind':    json2.Any('agent')
			'session': worker.id
		}
		'key':       attempt
		'input':     v.renewal(worker.id)!
		'why':       reason
		'raisedAt':  v.now
		'expiresAt': expires
		'members':   strings_any(members)
		'removed':   0
		'replies':   map[string]json2.Any{}
		'outcome':   json2.null
		'origin':    origin
		'dispatch':  map[string]json2.Any{}
		'attempts':  {
			attempt: json2.Any(str_field(origin, 'conversation'))
		}
		'copies':    map[string]json2.Any{}
	}
	v.docs['request/' + id] = json2.Any(row)
	v.elevation_intent = ElevationIntent{ actor: worker, at: at, request: id, expires: expires, reason: reason.runes().len, members: members }
	return worker_status(row)
}

fn (mut v PeopleView) stage_approval(actor Actor, row map[string]json2.Any, grant bool, args map[string]json2.Any) ! {
	answer := field(args, 'answer').as_map()
	if grant { question_answer(row, field(args, 'answer'))! }
	op := ElevationIntent{
		actor:   actor
		at:      str_field(row, 'workspace')
		request: str_field(row, 'request')
		expires: people_time(field(row, 'expiresAt'))!
		chosen:  if grant { str_field(answer, 'workspace') } else { '' }
		until:   if grant { people_time(field(answer, 'until'))! } else { i64(0) }
	}
	v.check_approval(op)!
	v.elevation_intent = op
	if !grant { return }
	session := request_session(row)
	v.elevation('elevate', {
		'workspace': json2.Any(op.chosen)
		'party':     field(row, 'by')
		'by':        directory_party(actor.id)
		'until':     op.until
		'request':   op.request
	}, Actor{ kind: 'server' })!
	v.docs[approval_prefix + session] = json2.Any({
		'session':   json2.Any(session)
		'workspace': op.chosen
		'request':   op.request
		'lasted':    if op.until == 0 { i64(0) } else { op.until - v.now }
	})
}

fn (v &PeopleView) validate_approval(key string, row map[string]json2.Any) ! {
	session := str_field(row, 'session')
	if key != approval_prefix + session || row.len != 4 || !directory_id(session) || !v.known(session)
		|| !directory_id(str_field(row, 'request')) || !label(str_field(row, 'workspace')) {
		return error(unavailable)
	}
	people_time(field(row, 'lasted'))!
}

fn at_conversation(row map[string]json2.Any, conv string) map[string]json2.Any {
	if 'copies' !in row { return row }
	copies := field(row, 'copies').as_map()
	placement := copies[conv] or { return row }
	mut placed := row.clone()
	for k in ['origin', 'dispatch', 'key'] { placed[k] = field(placement.as_map(), k) }
	return placed
}

fn validate_ask(row map[string]json2.Any) ! {
	origin := field(row, 'origin').as_map()
	first := str_field(origin, 'conversation')
	attempts := field(row, 'attempts').as_map()
	copies := field(row, 'copies').as_map()
	if field(row, 'attempts') !is map[string]json2.Any || field(row, 'copies') !is map[string]json2.Any
		|| !request_text(field(row, 'why'), 1, 500) || 'task' in origin || attempts.len !in 1 .. 4097
		|| str_field(attempts, str_field(row, 'key')) != first || first in copies || request_session(row) == ''
		|| str_field(field(row, 'rule').as_map(), 'kind') != 'first' {
		return error(unavailable)
	}
	for attempt, value in attempts {
		conv := value.str()
		prefix := 'worker-ask:' + conv + ':'
		if value !is string || !attempt.starts_with(prefix) || (conv != first && conv !in copies)
			|| !request_decimal(attempt.all_after(prefix).all_before(':')) || attempt.len > 1800 {
			return error(unavailable)
		}
	}
	for conv, data in copies {
		placed := at_conversation(row, conv)
		dest := field(placed, 'origin').as_map()
		if data !is map[string]json2.Any || data.as_map().len != 3 || 'task' in dest
			|| str_field(dest, 'conversation') != conv || str_field(attempts, str_field(placed, 'key')) != conv {
			return error(unavailable)
		}
		validate_dispatch(placed)!
	}
	outcome := field(row, 'outcome').as_map()
	if str_field(outcome, 'kind') == 'resolved' {
		answers := field(outcome, 'answers').as_array()
		if answers.len != 1 || field(answers[0].as_map(), 'answer') != field(outcome, 'result') {
			return error(unavailable)
		}
		question_answer(row, field(outcome, 'result'))!
	}
}
