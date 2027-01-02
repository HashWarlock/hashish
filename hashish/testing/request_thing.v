module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

// Sent to the Chord writer. There is no Make input or callback in a
// pending decision. A decline has no choice and never prepares an item.
struct MakeIntent {
	actor      Actor
	request    string
	at         string
	expires    i64
	chosen     string
	generation u64
	restore    u64
}

struct MakeTurn {
	intent MakeIntent
	prep   MakePreparation
	kind   MakeKind
	runs   string
}

fn (d &PeopleDirectory) make_boundary(op MakeIntent, v &PeopleView, opened i64, ctx context.Context) ! {
	if v.now < opened || !d.host.signed_person(op.actor) || d.settings.restore_epoch != op.restore
		|| d.settings.request_restore != '' || !d.delivery_live(ctx) {
		return error(unavailable)
	}
	row := v.row('request/' + op.request)!
	if str_field(row, 'type') != make_request_type || str_field(row, 'workspace') != op.at
		|| people_time(field(row, 'expiresAt'))! != op.expires {
		return error('forbidden/notGiven')
	}
	target := field(row, 'input').as_map()
	rank := v.question_rank(op.actor.id, op.at)!
	member := op.actor.id in question_members(row)
	catalog := v.make_catalog
	making := op.chosen != ''
	same := catalog.generation == op.generation
	matches := making && catalog.accepts(target, op.chosen)
	mut allowed := false
	if entry := catalog.kinds[op.chosen] {
		allowed = rank >= entry.minimum && v.make_limit(op.chosen).code == 0
	}
	any_choice := v.make_permits(target, rank)
	if !contracts.make_request_write(member, any_choice, !question_closed(row), v.now, op.expires, making,
		matches, allowed, same, thing_cancelled(ctx)) {
		if !member || !any_choice { return error('forbidden/notGiven') }
		if question_closed(row) { return error('invalid/requestSettled') }
		if v.now >= op.expires { return error('invalid/requestExpired') }
		return error('forbidden/mayNotMake')
	}
}

fn (d &PeopleDirectory) make_intent(actor Actor, row map[string]json2.Any, choice string) !MakeIntent {
	return MakeIntent{actor, str_field(row, 'request'), str_field(row, 'workspace'), people_time(field(row, 'expiresAt'))!, choice, d.settings.make_catalog.generation, d.settings.restore_epoch}
}

fn (d &PeopleDirectory) plan_make(actor Actor, mut v PeopleView, row map[string]json2.Any, args map[string]json2.Any) !MakeTurn {
	person := actor.id
	rank := v.question_rank(person, str_field(row, 'workspace'))!
	catalog := v.make_catalog
	if !v.may_answer(row, rank, person in question_members(row)) {
		return error('forbidden/notGiven')
	}
	if question_closed(row) { return error('invalid/requestSettled') }
	if v.now >= people_time(field(row, 'expiresAt'))! { return error('invalid/requestExpired') }
	answer := field(args, 'answer').as_map()
	name := str_field(answer, 'name')
	choice := str_field(answer, 'kind')
	if args.len != 1 || answer.len != 3 || 'input' !in answer || !directory_name(name) || !make_kind_name(choice) {
		return error('invalid/requestAnswer')
	}
	if !catalog.accepts(field(row, 'input').as_map(), choice) { return error('invalid/makeChoice') }
	entry := catalog.kinds[choice] or { return error('invalid/makeChoice') }
	if v.make_limit(choice).code != 0 { return error('forbidden/mayNotMake') }
	if rank < entry.minimum { return error('forbidden/needs' + entry.kind.at_least.capitalize()) }
	entry.full.validate('input', field(answer, 'input')) or { return error('invalid/makeInput') }
	intent := d.make_intent(actor, row, choice)!
	prep := MakePreparation{v.new_id()!, intent.request, intent.at, choice, name, person, encode(field(answer, 'input')), ''}
	return MakeTurn{intent, prep, entry.kind, ''}
}

// Run arbitrary preparation and cleanup outside the directory gate.
// A staged item remains invisible until both writes have committed.
fn (d &PeopleDirectory) start_answer(turn MakeTurn, ctx context.Context) ! {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut v := d.question_snapshot()!
	d.make_boundary(turn.intent, v, v.now, ctx)!
	v.allow_run(turn.prep.kind, turn.runs, false)!
	d.remember_make(mut v, turn, ctx)!
}

fn (t TestThings) perform_make(plan MakeTurn, ctx context.Context) !string {
	d := t.service.directory or { return error(unavailable) }
	prepared, runs := prepare_run(plan.kind, plan.prep, '', false, ctx)!
	turn := MakeTurn{ ...plan, runs: runs, prep: MakePreparation{ ...plan.prep, prepared: prepared } }
	d.start_answer(turn, ctx)!
	mut committed := false
	defer {
		if turn.journals() { d.release_make(turn.prep.thing) }
	}
	defer {
		match contracts.make_request_finish(turn.kind.making != none || committed, committed) {
			1 {
				if retire := turn.kind.deleted {
					d.retire_make(turn.prep.thing, turn.prep.kind, retire, context.background()) or {}
				}
			}
			2 {
				if notify := turn.kind.made { t.deliver_made(turn.prep.thing, notify, ctx) or {} }
			}
			else {}
		}
	}
	if run := turn.kind.making {
		run(turn.prep, ctx)!
	}
	result := d.complete_make(turn, ctx)!
	committed = true
	return result
}

fn (d &PeopleDirectory) complete_make(turn MakeTurn, ctx context.Context) !string {
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	mut v := d.question_snapshot()!
	op := turn.intent
	d.make_boundary(op, v, v.now, ctx)!
	v.make_intent = op
	p := turn.prep
	v.allow_run(p.kind, turn.runs, false)!
	if 'thing/' + p.thing in v.docs { return error(unavailable) }
	if turn.journals() {
		key := make_pending_prefix + p.thing
		if key !in d.settings.delivering || str_field(v.row(key)!, 'kind') != p.kind {
			return error(unavailable)
		}
		v.docs.delete(key)
	}
	by := directory_party(p.person)
	mut made := {
		'thing':       json2.Any(p.thing)
		'workspace':   p.workspace
		'kind':        p.kind
		'name':        p.name
		'by':          by
		'madeAt':      v.now
		'makeRequest': p.request
	}
	if turn.kind.applies_only_below { made['belowOnly'] = true }
	if turn.kind.single { made['single'] = true }
	if turn.runs != '' { made['runs'] = turn.runs }
	if p.kind == 'test.guard' { made['placeAtLeast'] = 'admin' }
	v.docs['thing/' + p.thing] = json2.Any(made)
	v.system_grant(p.thing, 'person/' + p.person, by, 'admin', 'maker')
	if turn.kind.pending != none {
		v.put_pending(p.thing, p.workspace, '', p.kind, p.input)!
	} else if turn.kind.made != none {
		v.docs['made/' + p.thing] = json2.Any({
			'thing':     json2.Any(p.thing)
			'workspace': p.workspace
			'attempts':  0
		})
	}
	key := 'request/' + p.request
	mut row := v.row(key)!.clone()
	reply := json2.Any({
		'kind':    json2.Any('answer')
		'at':      v.now
		'version': 1
		'answer':  {
			'kind': json2.Any(p.kind)
			'name': p.name
		}
	})
	row['replies'] = json2.Any({
		p.person: reply
	})
	outcome := json2.Any({
		'request': json2.Any(p.request)
		'at':      v.now
		'kind':    'resolved'
		'result':  {
			'thing': json2.Any(p.thing)
		}
		'answers': v.question_answers(row)
	})
	row['outcome'] = outcome
	v.docs[key] = json2.Any(row)
	v.validate()!
	d.publish(v, ctx)!
	return encode(outcome)
}

// Validate the frozen target without consulting the current registry.
// Input to the maker must never survive in either stored reply shape.
fn validate_make_request(row map[string]json2.Any) ! {
	origin := field(row, 'origin').as_map()
	if form_version(row) != 1 || request_session(row) == '' || 'origin' !in row || 'task' in origin
		|| str_field(field(row, 'rule').as_map(), 'kind') != 'first' {
		return error(unavailable)
	}
	outcome := field(row, 'outcome').as_map()
	replies := field(row, 'replies').as_map()
	if str_field(outcome, 'kind') != 'resolved' {
		if replies.values().any(str_field(it.as_map(), 'kind') == 'answer') {
			return error(unavailable)
		}
		return
	}
	result := field(outcome, 'result').as_map()
	answers := field(outcome, 'answers').as_array()
	if result.len != 1 || !directory_id(str_field(result, 'thing')) || answers.len > 1 || replies.len != answers.len
		|| people_time(field(outcome, 'at'))! >= people_time(field(row, 'expiresAt'))! {
		return error(unavailable)
	}
	// Removing a person also removes their reply and public attribution.
	// The created item and its result id still stand.
	if answers.len == 0 {
		if people_time(field(row, 'removed'))! == 0 { return error(unavailable) }
		return
	}
	answer := field(answers[0].as_map(), 'answer')
	question_answer(row, answer)!
	target := field(row, 'input').as_map()
	if make_category(target) == 1 && str_field(target, 'kind') != str_field(answer.as_map(), 'kind') {
		return error(unavailable)
	}
}
