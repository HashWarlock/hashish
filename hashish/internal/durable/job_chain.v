module durable

import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field, valid_uuid }
import json2
import rand

// Both graceful and abrupt loss revoke all outstanding invocation tickets,
// wake existing waiters and give up the single writer's lease.
fn (mut host JobOwner) fence() {
	host.closed = true
	for row in host.rows {
		mut p := row.promise
		p.settle('', job_closed)
	}
	host.rows.clear()
	host.reports.clear()
	host.release()
}

// Simulate loss of the store in a trusted host test. Do not write back a
// stopped marker. Recovery sees the same reservation as after process loss.
pub fn interrupt_job_host(job JobHost) {
	mut host := job.owner
	host.gate.lock()
	defer { host.gate.unlock() }
	if !host.closed { host.fence() }
}

// Replace the exhausted run and its state in one Chord commit. The host
// supplies the process identity. No caller can substitute another key,
// target or argument through the detached invocation.
pub fn chain_interrupted_job(work JobInvocation, incarnation string) !JobRun {
	if !valid_uuid(incarnation) { return error(job_invalid) }
	mut host := work.owner
	host.enter()!
	defer { host.gate.unlock() }
	i := work.position(host, 4)!
	old := host.rows[i]
	payload := parse_json(old.args)!
	if payload !is map[string]json2.Any { return error(job_invalid) }
	mut next := payload.as_map().clone()
	next['crashedIn'] = incarnation
	validated := host.def.arguments(encode(next)) or { '' }
	outcome := old.answer()!.as_map()
	failure := field(outcome, 'error')
	interrupted := str_field(outcome, 'kind') == 'failed' && failure is map[string]json2.Any
		&& str_field(failure.as_map(), 'kind') == 'restart_limit'
	id := rand.uuid_v7()
	if !contracts.thing_job_chain(host.def.resume == 'rerun', old.phase == 4, interrupted,
		old.restarts, validated != '', job_index(host.rows, id) < 0) {
		return error(job_invalid)
	}
	row := host.new_run(id, old.key, validated)!
	mut rows := host.rows.clone()
	rows.delete(i)
	rows << row
	host.publish(rows)!
	mut promise := old.promise
	promise.settle(encode(outcome), '')
	return JobRun{row.promise, row.id}
}
