module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { ModelFailure, digest, encode, field, sha, str_field, valid_digest, valid_thinking_level }
import hashish.internal.schema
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
	retained    i64
	meter       string
	metadata    map[string]json2.Any
	input       map[string]json2.Any
	guard       fn () ! @[required]
	policy      schema.RetryPolicy
	cancel      bool
	scheduled   fn () ! @[required]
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

fn prepare_summary(root string, product string, actor string, pin string, request_args map[string]json2.Any,
	guard fn () !, retries SummaryRetry) !SummaryDraft {
	mut args := request_args.clone()
	cancel := str_field(args, 'action') == 'cancel_summary'
	mut policy := schema.RetryPolicy{}
	if cancel || 'allowDraftRetry' in args {
		if field(args, 'allowDraftRetry') != json2.Any(true) {
			return error('Explicit retry consent required')
		}
		policy = schema.retry_policy(retries.approved)!
		if !policy.enabled || policy.limit == 0 { return error('Retry unavailable for this model') }
		if cancel { args['action'] = 'draft_summary' }
	}
	validate_actor(actor)!
	validate_scope(product)!
	id := str_field(args, 'id')
	validate_id(id)!
	request := str_field(args, 'requestId')
	validate_id(request)!
	for key, _ in args {
		if key !in ['action', 'id', 'requestId', 'revision', 'keepRecentTokens', 'hash', 'provider',
			'modelId', 'thinkingLevel', 'focus', 'allowDraftRetry'] {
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
	mut identity := {
		'actor':   json2.Any(actor)
		'product': product
		'policy':  pin
		'request': args
		'input':   input
	}
	if policy.enabled { identity['retryPolicy'] = retries.approved }
	return SummaryDraft{
		policy:      policy
		cancel:      cancel
		scheduled:   retries.scheduled
		root:        root
		product:     product
		room:        id
		revision:    revision
		object:      'summary-drafts-' + sha(actor + ':' + id)[7..]
		key:         'draft-' + request
		fingerprint: digest(identity)
		retained:    field(plan, 'retainedTokens').i64()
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
		if d.policy.enabled { check_draft_record(prior)! }
	}
	if !matches { return error('Summary request changed') }
	if d.cancel { return d.cancel_retry(snapshot, prior, matches)! }
	mut busy := false
	if 'active' in snapshot.docs {
		fence, _ := draft_fence(field(snapshot.docs, 'active').as_map(), now)!
		busy = fence == 1
	}
	route := if d.policy.enabled {
		d.retry_route(prior, state, attempts, busy, now)!
	} else {
		contracts.summary_draft_route(state, matches, attempts, busy)
	}
	if route == 4 {
		// A crash consumes its authorized attempt. Record a sleep first,
		// so a restart cannot bypass the provider's backoff or budget.
		fence, until := draft_fence(prior, now)!
		if fence != 2 { return error('Summary lease changed') }
		stale := DraftClaim{
			lease:  str_field(prior, 'lease')
			until:  until
			record: prior
		}
		return DraftClaim{ cached: d.schedule_retry(stale, ModelFailure{ interrupted: true }, now, true)! }
	}
	if route == 3 {
		d.check()!
		return DraftClaim{ cached: d.wait_receipt(prior) }
	}
	if route == 2 {
		cached := d.response(prior)!
		if str_field(prior, 'checksum') != digest(cached) {
			return error('Invalid summary receipt')
		}
		d.check()!
		return DraftClaim{ cached: cached }
	}
	if route != 1 { return error('Summary draft unavailable. Check the request and active lease.') }
	lease := rand.uuid_v4()
	until := lease_deadline(now, true)!
	mut row := {
		'state':    json2.Any('running')
		'digest':   d.fingerprint
		'attempts': attempts + 1
		'workerId': provider_id
	}
	if d.policy.enabled {
		row['lease'] = lease
		row['until'] = until
		seal_draft(mut row)
	}
	reservation := DraftClaim{ lease: lease, until: until, record: row }
	chord.commit_checked(d.root, d.product, d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint, {
		d.key:    json2.Any(reservation.record)
		'active': json2.Any({
			'lease': json2.Any(reservation.lease)
			'until': reservation.until
		})
	}, [], fn [d] () ! { d.check()! })!
	return reservation
}

fn (d SummaryDraft) owns(reservation DraftClaim, snapshot chord.Snapshot) bool {
	active := field(snapshot.docs, 'active').as_map()
	_, until := draft_fence(active, 0) or { return false }
	return reservation.lease != '' && str_field(active, 'lease') == reservation.lease
		&& until == reservation.until
		&& digest(field(snapshot.docs, d.key)) == digest(reservation.record)
}

// A response and its usage delta commit together, without advancing the
// shared room. The read-only guard runs inside the Chord writer lock.
fn (d SummaryDraft) settle(reservation DraftClaim, result map[string]json2.Any) !json2.Any {
	// Cancelling a different, sleeping request can advance this private
	// object's revision. Retry only the write, checking ownership anew.
	for i in 0 .. 3 {
		return d.store_result(reservation, result) or {
			if i < 2 && err.msg() == 'Revision conflict' { continue }
			return err
		}
	}
	return error('Summary storage unavailable')
}

fn (d SummaryDraft) store_result(reservation DraftClaim, result map[string]json2.Any) !json2.Any {
	snapshot := chord.select_docs(d.root, d.product, d.object, [d.key, 'active', d.meter,
		'models-' + d.meter])!
	owns := d.owns(reservation, snapshot)
	if !owns { return error('Summary lease changed') }
	mut row := reservation.record.clone()
	mut put := map[string]json2.Any{}
	if result.len == 0 {
		row['state'] = 'failed'
		if d.policy.enabled { seal_draft(mut row) }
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
	if d.policy.enabled { seal_draft(mut row) }
	put[d.key] = row
	put_usage(snapshot, d.meter, str_field(d.metadata, 'provider'), result, mut put)!
	chord.commit_checked(d.root, d.product, d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint,
		put, ['active'], fn [d, reservation, owns] () ! {
			approved := if _ := d.guard() { true } else { false }
			reviewed := chord.select_docs(d.root, d.product, d.room, ['summary'])!.revision == d.revision
			if !contracts.summary_draft_settle(owns, contracts.lease_window(reservation.until,
				time.now().unix_milli()) == 1, reviewed, approved) {
				return error('Summary authorization or lease changed')
			}
		})!
	return response
}

pub fn draft_summary(root string, product string, actor string, pin string, args map[string]json2.Any,
	guard fn () !, invoke fn (map[string]json2.Any) !json2.Any) !json2.Any {
	return draft_summary_with_policy(root, product, actor, pin, args, guard, invoke, SummaryRetry{})!
}

pub fn draft_summary_with_policy(root string, product string, actor string, pin string, args map[string]json2.Any,
	guard fn () !, invoke fn (map[string]json2.Any) !json2.Any, retries SummaryRetry) !json2.Any {
	d := prepare_summary(root, product, actor, pin, args, guard, retries)!
	return d.run(invoke)
}

fn (d SummaryDraft) run(invoke fn (map[string]json2.Any) !json2.Any) !json2.Any {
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
	if d.policy.enabled && !d.owns(reservation, chord.select_docs(d.root, d.product, d.object, [
		d.key,
		'active',
	])!) {
		return error('Summary lease changed')
	}
	if contracts.lease_window(reservation.until, time.now().unix_milli()) != 1 {
		return error('Summary lease expired')
	}
	reply := invoke(input) or {
		if err is ModelFailure && (d.policy.enabled || err.usage != none) {
			waiting := d.schedule_retry(reservation, err, time.now().unix_milli(), false) or {
				return error('Summary inference failed')
			}
			completed = true
			if waiting is json2.Null { return error('Summary inference failed') }
			return waiting
		}
		return error('Summary inference failed')
	}
	if reply !is map[string]json2.Any { return error('Invalid summary response type') }
	output := reply.as_map()
	if output.len == 0 { return error('Empty summary response') }
	response := d.settle(reservation, output) or { return error('Summary draft could not be saved') }
	completed = true
	d.check()!
	return response
}
