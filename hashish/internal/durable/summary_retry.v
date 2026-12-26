module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { ModelFailure, digest, field, str_field }
import hashish.internal.schema
import json2
import rand
import time

// Only the engine supplies a reviewed manifest. An explicit request can
// accept that budget, never set its own delay, reason or retry limit.
pub struct SummaryRetry {
pub:
	approved  map[string]json2.Any
	scheduled fn () ! = fn () ! {}
}

fn summary_retry_action(policy schema.RetryPolicy, attempt int, now i64, failure ModelFailure) !i64 {
	if failure.context_overflow { return 0 }
	if failure.interrupted && (failure.http_status != 0 || failure.provider_limit) {
		return error('Inconsistent summary failure')
	}
	transient := failure.interrupted || contracts.retry_http(failure.http_status, failure.provider_limit)
	if !contracts.retry_allowed(policy.enabled, transient, attempt, policy.limit) { return 0 }
	if failure.retry_after_ms != 0
		&& !contracts.retry_hint_valid(failure.http_status, failure.retry_after_ms) { return 0 }
	delay := contracts.provider_wait(delay_for(policy, attempt), policy.cap_ms, failure.retry_after_ms)
	if delay == 0 { return 0 }
	at := contracts.retry_deadline(now, delay)
	if at <= now { return error('Invalid summary retry deadline') }
	return at
}

fn (d SummaryDraft) wait_receipt(row map[string]json2.Any) json2.Any {
	mut result := d.metadata.clone()
	result['status'] = 'retry'
	result['attempt'] = field(row, 'attempts')
	result['maxRetries'] = d.policy.limit
	result['retry'] = field(row, 'retry')
	return result
}

// Bind every opted-in checkpoint to the exact worker request and attempt.
// The policy digest is separately bound into the request fingerprint.
fn seal_draft(mut row map[string]json2.Any) {
	row.delete('seal')
	row['seal'] = digest(row)
}

fn check_draft_record(row map[string]json2.Any) ! {
	mut data := row.clone()
	data.delete('seal')
	if str_field(row, 'seal') != digest(data) { return error('Invalid private summary checkpoint') }
}

fn (d SummaryDraft) cancel_retry(snapshot chord.Snapshot, prior map[string]json2.Any, matches bool) !DraftClaim {
	state := str_field(prior, 'state')
	decision := contracts.summary_cancel(state, matches, d.policy.enabled)
	if decision == 0 { return error('No matching summary to cancel') }
	mut result := d.metadata.clone()
	result['status'] = 'cancelled'
	if decision == 1 {
		mut row := {
			'state':    json2.Any('cancelled')
			'attempts': field(prior, 'attempts')
			'workerId': field(prior, 'workerId')
			'digest':   d.fingerprint
		}
		seal_draft(mut row)
		active := field(snapshot.docs, 'active').as_map()
		mut remove := []string{}
		if state == 'running' && str_field(active, 'lease') == str_field(prior, 'lease') {
			remove << 'active'
		}
		chord.commit_checked(d.root, d.product, d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint,
			{
				d.key: json2.Any(row)
			}, remove, fn [d] () ! { d.check()! })!
	}
	d.check()!
	return DraftClaim{ cached: result }
}

fn (d SummaryDraft) retry_route(prior map[string]json2.Any, state string, attempts int, busy bool, now i64) !int {
	mut due := false
	if state == 'retry' {
		// Recompute the deadline from the approved settings on every wake,
		// including early probes made from a second host process.
		sleeping := {
			'status': json2.Any('pending')
			'retry':  field(prior, 'retry')
		}
		at := retry_at(sleeping, d.policy, attempts)!
		due = contracts.scheduled_claim('pending', true, false, now, at) == 1
	}
	return contracts.summary_retry_route(state, attempts, d.policy.limit, busy, due)
}

// A worker signal can replace a running lease with a durable sleep. A
// metered terminal failure returns null after settling the same lease.
fn (d SummaryDraft) schedule_retry(reservation DraftClaim, failure ModelFailure, now i64, expired bool) !json2.Any {
	attempt := number(field(reservation.record, 'attempts'))!
	at := summary_retry_action(d.policy, attempt, now, failure)!
	if at == 0 && failure.usage == none { return error('Summary cannot retry') }
	for i in 0 .. 3 {
		return d.store_retry(reservation, failure, now, at, expired) or {
			if i < 2 && err.msg() == 'Revision conflict' { continue }
			return err
		}
	}
	return error('Summary storage unavailable')
}

fn (d SummaryDraft) store_retry(reservation DraftClaim, failure ModelFailure, now i64, at i64, expired bool) !json2.Any {
	meter := 'failed-' + d.meter
	mut names := [d.key, 'active']
	if observation := failure.usage {
		if expired || ('modelId' in d.input && observation.model != str_field(d.input, 'modelId')) {
			return error('Invalid summary attempt')
		}
		names << [meter, 'models-' + meter]
	}
	snapshot := chord.select_docs(d.root, d.product, d.object, names)!
	expected := if expired { 2 } else { 1 }
	if !d.owns(reservation, snapshot) || contracts.lease_window(reservation.until, now) != expected {
		return error('Summary lease changed')
	}
	mut row := reservation.record.clone()
	if at == 0 {
		row['state'] = 'failed'
	} else {
		row['state'] = 'retry'
		attempt := number(field(row, 'attempts'))!
		row['retry'] = retry_record(d.policy, attempt, now, at, failure.interrupted)
	}
	if d.policy.enabled { seal_draft(mut row) }
	mut put := {d.key: json2.Any(row)}
	if failure.usage != none {
		put_usage(snapshot, meter, str_field(d.metadata, 'provider'), failure_usage(failure)!, mut put)!
	}
	chord.commit_checked(d.root, d.product, d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint,
		put, ['active'], fn [d, reservation, expected] () ! {
			d.check()!
			if contracts.lease_window(reservation.until, time.now().unix_milli()) != expected {
				return error('Summary lease changed')
			}
		})!
	if at == 0 { return json2.null }
	d.scheduled()!
	d.check()!
	return d.wait_receipt(row)
}
