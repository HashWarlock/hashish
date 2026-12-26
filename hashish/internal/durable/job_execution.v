module durable

import hashish.internal.contracts
import hashish.internal.model { encode, parse_json }
import json2

// One lease on a body or final handler. All JSON values are detached from
// the stored row. An invocation becomes stale on settlement, retry or close.
@[noinit]
pub struct JobInvocation {
	owner  &JobOwner
	ticket i64
	step   int
pub:
	id      string
	phase   string
	args    json2.Any
	state   json2.Any
	outcome json2.Any
}

// Claim at most one ready action in start order. Return it only after any
// reservation or synthetic outcome has committed.
pub fn (j JobHost) claim() ![]JobInvocation {
	mut host := j.owner
	host.enter()!
	defer { host.gate.unlock() }
	now := host.clock()
	for i, row in host.rows {
		action := contracts.job_dispatch(row.phase, row.ticket != 0, row.marked, row.resuming,
			host.def.resume == 'abandon', row.due <= now)
		if action == 0 { continue }
		if host.next == max_i64 { return error(job_busy) }
		mut rows := host.rows.clone()
		if action == 1 {
			rows[i].phase = 2
		} else if action in [2, 3] {
			rows[i].phase = 4
			rows[i].outcome = if action == 2 { job_cancelled } else { job_abandoned }
		}
		host.next++
		rows[i].ticket = host.next
		rows[i].resuming = false
		current := rows[i]
		work := JobInvocation{
			owner:   host
			ticket:  current.ticket
			step:    current.phase
			id:      current.id
			phase:   job_phases[current.phase]
			args:    parse_json(current.args)!
			state:   if current.state != '' {
				parse_json(current.state)!
			} else {
				json2.Any(json2.null)
			}
			outcome: if current.phase == 4 { current.answer()! } else { json2.Any(json2.null) }
		}
		host.publish(rows)!
		return [work]
	}
	return []
}

// Called while holding the owner's gate.
fn (work JobInvocation) position(host &JobOwner, expected int) !int {
	i := job_index(host.rows, work.id)
	if i < 0 || work.step != expected || !contracts.job_token(host.closed, host.rows[i].ticket,
		work.ticket, host.rows[i].phase, work.step) {
		return error(job_released)
	}
	return i
}

pub fn (work JobInvocation) aborted() bool {
	host := work.owner
	host.gate.lock()
	defer { host.gate.unlock() }
	i := work.position(host, work.step) or { return true }
	return host.rows[i].marked
}

pub fn (work JobInvocation) progress(text string) ! {
	mut host := work.owner
	host.enter()!
	defer { host.gate.unlock() }
	i := work.position(host, 2)!
	def := host.def.state or { return error(job_invalid) }
	if text.len > 65536 { return error(job_invalid) }
	state := def.checked(doc_json(text)!)!
	if state.len > 65536 { return error(job_invalid) }
	if host.rows[i].state == state { return }
	mut rows := host.rows.clone()
	rows[i].state = state
	rows[i].restarts = 0
	host.publish(rows)!
}

pub fn (work JobInvocation) succeed(result string) ! {
	if result.len > 131072 { return error(job_invalid) }
	value := doc_json(result) or { return error(job_invalid) }
	outcome := '{"kind":"done","result":' + encode(value) + '}'
	if outcome.len > 131072 { return error(job_invalid) }
	work.settle(true, outcome)!
}

// Discard exception details. They can contain credentials or private inputs.
pub fn (work JobInvocation) fail() ! {
	work.settle(false, '')!
}

fn (work JobInvocation) settle(returned bool, outcome string) ! {
	mut host := work.owner
	host.enter()!
	defer { host.gate.unlock() }
	i := work.position(host, 2)!
	action := contracts.job_outcome(returned, host.rows[i].marked)
	mut rows := host.rows.clone()
	rows[i].outcome = match action {
		1 { outcome }
		2 { job_cancelled }
		else { job_threw }
	}
	rows[i].phase = 4
	rows[i].ticket = 0
	host.publish(rows)!
	if action == 3 { host.report('job_failed', work.id) }
}

// A successful final handler retires the row before releasing waiters.
pub fn (work JobInvocation) finish() ! {
	mut host := work.owner
	host.enter()!
	defer { host.gate.unlock() }
	i := work.position(host, 4)!
	mut rows := host.rows.clone()
	answer := encode(rows[i].answer()!)
	mut promise := rows[i].promise
	rows.delete(i)
	host.publish(rows)!
	promise.settle(answer, '')
}

// Return milliseconds to the next attempt or zero if explicit review is due.
pub fn (work JobInvocation) retry_finish() !int {
	mut host := work.owner
	host.enter()!
	defer { host.gate.unlock() }
	i := work.position(host, 4)!
	mut rows := host.rows.clone()
	delay := contracts.job_delay(rows[i].failures, rows[i].delay_step)
	rows[i].ticket = 0
	if delay == 0 {
		rows[i].phase = 5
	} else {
		rows[i].failures++
		rows[i].delay_step++
		now := host.clock()
		rows[i].due = if now > max_i64 - delay { max_i64 } else { now + delay }
	}
	host.publish(rows)!
	host.report('job_finish_failed', work.id)
	return delay
}
