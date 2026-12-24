module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, sha, str_field, valid_digest, valid_thinking_level }
import hashish.internal.security { outcome_matches }
import json2
import rand
import time

// Private objects deliberately have no room UUID, summary, event or message
// index. Only their per-principal usage documents join product reporting.
struct SummaryDraft {
	root        string
	product     string
	room        string
	revision    int
	object      string
	key         string
	fingerprint string
	meter       string
	metadata    map[string]json2.Any
	input       map[string]json2.Any
	guard       fn () ! @[required]
}

fn draft_input(source map[string]json2.Any, args map[string]json2.Any) !map[string]json2.Any {
	mut input := {
		'prompt':  field(source, 'instructions')
		'context': json2.Any({
			'purpose':    json2.Any('summary')
			'trust':      'untrusted'
			'system':     field(source, 'system')
			'transcript': field(source, 'transcript')
		})
	}
	for key in ['modelId', 'thinkingLevel'] {
		if key in args { input[key] = field(args, key) }
	}
	// Reserve space for the worker name, protocol envelope and host-issued ID.
	if encode(input).len > 65536 - 512 || !outcome_matches('noCredentials', json2.Any(json2.null), input) {
		return error('Summary input unavailable')
	}
	return input
}

pub fn can_draft_plan(plan map[string]json2.Any) bool {
	source := summary_source(plan, '') or { return false }
	draft_input(source, {}) or { return false }
	return true
}

fn prepare_draft(root string, product string, actor string, pin string, args map[string]json2.Any,
	guard fn () !) !SummaryDraft {
	validate_actor(actor)!
	validate_scope(product)!
	id := str_field(args, 'id')
	validate_id(id)!
	request := str_field(args, 'requestId')
	validate_id(request)!
	for key, _ in args {
		if key !in ['action', 'id', 'requestId', 'revision', 'keepRecentTokens', 'hash', 'provider',
			'modelId', 'thinkingLevel', 'focus'] {
			return error('Unexpected summary field')
		}
	}
	provider := str_field(args, 'provider')
	focus := str_field(args, 'focus')
	if str_field(args, 'action') != 'draft_summary' || !valid_digest(pin) || !valid_name(provider)
		|| ('modelId' in args && !valid_model(str_field(args, 'modelId')))
		|| ('thinkingLevel' in args && ('modelId' !in args || !valid_thinking_level(str_field(args, 'thinkingLevel'))))
		|| ('focus' in args && focus == '') {
		return error('Invalid summary draft request')
	}
	guard()!
	revision := number(field(args, 'revision'))!
	plan := summary_plan(root, product, id, revision, number(field(args, 'keepRecentTokens'))!)!.as_map()
	through := number(field(plan, 'through'))!
	if !contracts.durable_summary_cut(number(field(plan, 'previousThrough'))!, through,
		number(field(plan, 'total'))!, field(args, 'hash') == field(plan, 'hash')) {
		return error('Review the current summary selection')
	}
	input := draft_input(summary_source(plan, focus)!, args)!
	_, user := actor.split_once('@') or { return error('Expected signed-in actor') }
	return SummaryDraft{
		root:        root
		product:     product
		room:        id
		revision:    revision
		object:      'summary-drafts-' + sha(actor + ':' + id)[7..]
		key:         'draft-' + request
		fingerprint: digest({
			'actor':   json2.Any(actor)
			'product': product
			'policy':  pin
			'request': args
			'input':   input
		})
		meter:       meter_key(user)!
		metadata:    {
			'product':   json2.Any(product)
			'id':        id
			'revision':  revision
			'requestId': request
			'hash':      field(plan, 'hash')
			'through':   through
			'provider':  provider
		}
		input:       input
		guard:       guard
	}
}

fn (d SummaryDraft) check() ! {
	d.guard()!
	if chord.select_docs(d.root, d.product, d.room, ['summary'])!.revision != d.revision {
		return error('Revision conflict')
	}
}

fn (d SummaryDraft) response(row map[string]json2.Any) !json2.Any {
	text := str_field(row, 'text')
	model_id := str_field(row, 'model')
	if !valid_model(model_id) || ('modelId' in d.input && model_id != str_field(d.input, 'modelId'))
		|| !text_ok(text, 1024, true) || text.trim_space() != text
		|| text.to_lower().contains('<think') || text.to_lower().contains('</think')
		|| text.to_lower().contains('<reasoning') || text.to_lower().contains('</reasoning') {
		return error('Invalid summary draft')
	}
	mut response := d.metadata.clone()
	response['text'] = text
	response['model'] = model_id
	return response
}

struct DraftClaim {
	lease  string
	until  i64
	record map[string]json2.Any
	cached json2.Any = json2.null
}

// One active dispatch per principal, agent and room. A crash may leave a
// lease. Only an exact retry reuses its provider idempotency key.
fn (d SummaryDraft) reserve(now i64) !DraftClaim {
	snapshot := chord.select_docs(d.root, d.product, d.object, [d.key, 'active'])!
	mut attempts := 0
	mut provider_id := rand.uuid_v4()
	mut state := 'new'
	mut matches := true
	prior := field(snapshot.docs, d.key).as_map()
	if d.key in snapshot.docs {
		state = str_field(prior, 'state')
		attempts = number(field(prior, 'attempts'))!
		provider_id = str_field(prior, 'workerId')
		validate_id(provider_id)!
		matches = attempts > 0 && str_field(prior, 'digest') == d.fingerprint
	}
	busy := 'active' in snapshot.docs && field(field(snapshot.docs, 'active').as_map(), 'until').i64() > now
	route := contracts.summary_draft_route(state, matches, attempts, busy)
	if route == 2 {
		cached := d.response(prior)!
		if str_field(prior, 'checksum') != digest(cached) {
			return error('Invalid summary receipt')
		}
		d.check()!
		return DraftClaim{ cached: cached }
	}
	if route != 1 { return error('Summary draft unavailable. Check the request and active lease.') }
	reservation := DraftClaim{
		lease:  rand.uuid_v4()
		until:  now + contracts.durable_lease(true)
		record: {
			'state':    json2.Any('running')
			'digest':   d.fingerprint
			'attempts': attempts + 1
			'workerId': provider_id
		}
	}
	chord.commit_checked(d.root, d.product, d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint, {
		d.key:    json2.Any(reservation.record)
		'active': json2.Any({
			'lease': json2.Any(reservation.lease)
			'until': reservation.until
		})
	}, [], fn [d] () ! { d.check()! })!
	return reservation
}

// A response and its usage delta commit together, without advancing the
// shared room. The read-only guard runs inside the Chord writer lock.
fn (d SummaryDraft) settle(reservation DraftClaim, result map[string]json2.Any) !json2.Any {
	snapshot := chord.select_docs(d.root, d.product, d.object, [d.key, 'active', d.meter,
		'models-' + d.meter])!
	active := field(snapshot.docs, 'active').as_map()
	owns := str_field(active, 'lease') == reservation.lease && field(active, 'until').i64() == reservation.until
		&& digest(field(snapshot.docs, d.key)) == digest(reservation.record)
	if !owns { return error('Summary lease changed') }
	mut row := reservation.record.clone()
	mut put := map[string]json2.Any{}
	if result.len == 0 {
		row['state'] = 'failed'
		put[d.key] = row
		chord.commit(d.root, d.product, d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint, put, ['active'])!
		return json2.null
	}
	if result.len != 4 + int('stopReason' in result)
		|| ('stopReason' in result && str_field(result, 'stopReason') != 'stop')
		|| !contracts.durable_usage(number(field(result, 'inputTokens'))!, number(field(result, 'outputTokens'))!)
		|| !text_ok(str_field(result, 'text'), 1024, true) {
		return error('Invalid summary response')
	}
	row['state'] = 'complete'
	row['model'] = field(result, 'model')
	row['text'] = str_field(result, 'text').trim_space()
	response := d.response(row)!
	row['checksum'] = digest(response)
	put[d.key] = row
	put_usage(snapshot, d.meter, str_field(d.metadata, 'provider'), result, mut put)!
	chord.commit_checked(d.root, d.product, d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint,
		put, ['active'], fn [d, reservation, owns] () ! {
			approved := if _ := d.guard() { true } else { false }
			reviewed := chord.select_docs(d.root, d.product, d.room, ['summary'])!.revision == d.revision
			if !contracts.summary_draft_settle(owns, time.now().unix_milli() < reservation.until, reviewed, approved) {
				return error('Summary authorization or lease changed')
			}
		})!
	return response
}

pub fn draft_summary(root string, product string, actor string, pin string, args map[string]json2.Any,
	guard fn () !, invoke fn (map[string]json2.Any) !json2.Any) !json2.Any {
	d := prepare_draft(root, product, actor, pin, args, guard)!
	reservation := d.reserve(time.now().unix_milli())!
	if reservation.cached !is json2.Null { return reservation.cached }
	mut completed := false
	defer {
		// A controlled failure never exposes provider diagnostics or leaves
		// an active lease. A process loss is recoverable after expiry.
		if !completed { d.settle(reservation, {}) or {} }
	}
	mut input := d.input.clone()
	input['requestId'] = field(reservation.record, 'workerId')
	d.check()!
	if time.now().unix_milli() >= reservation.until { return error('Summary lease expired') }
	reply := invoke(input) or { return error('Summary inference failed') }
	if reply !is map[string]json2.Any { return error('Invalid summary response type') }
	output := reply.as_map()
	if output.len == 0 { return error('Empty summary response') }
	response := d.settle(reservation, output) or { return error('Summary draft could not be saved') }
	completed = true
	d.check()!
	return response
}
