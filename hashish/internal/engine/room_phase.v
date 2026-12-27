module engine

import hashish.internal.durable
import hashish.internal.model { ModelFailure, field, str_field }
import hashish.internal.telemetry
import json2
import time

// Created only after a fresh claim. The private identifiers fence writes,
// and never become telemetry labels.
struct RoomPhase {
	trace       telemetry.RunTrace
	agent       string
	provider    string
	phase       telemetry.TaskPhase
	timer       time.StopWatch
	stream      &telemetry.StreamTimings = &telemetry.StreamTimings{}
	root        string
	product     string
	actor       string
	id          string
	task_id     string
	lease       string
	attempt     int
	claimed_at  string
mut:
	// A committed read renews this attempt while the model continues.
	lease_until i64
}

fn (h Harness) room_phase(host Host, phase telemetry.TaskPhase, id string, task_id string, task map[string]json2.Any) RoomPhase {
	return RoomPhase{
		trace:       host.trace
		agent:       host.actor
		provider:    str_field(task, 'provider')
		phase:       phase
		timer:       time.new_stopwatch()
		root:        h.root
		product:     h.broker.product_id
		actor:       host.actor + '@' + host.user
		id:          id
		task_id:     task_id
		lease:       str_field(task, 'lease')
		attempt:     field(task, 'attempt').int()
		claimed_at:  str_field(task, 'updatedAt')
		lease_until: field(task, 'leaseUntil').i64()
	}
}

fn (p RoomPhase) record(checkpoint json2.Any) ! {
	task := checkpoint.as_map()
	p.trace.record_phase(p.agent, p.phase, str_field(task, 'status'), 'retry' in task || 'deferred' in task, p.timer)!
	if p.phase == .request {
		p.stream.record(p.trace, p.agent)!
		p.stream.record_stream(p.trace, p.provider, str_field(task, 'status'))!
	}
}

// A cancellation revokes the lease. Only attribute an abort to this
// attempt if it was still the owner. Another worker may have taken over.
fn (p RoomPhase) record_abort() ! {
	task := durable.task_info(p.root, p.product, p.id, p.task_id) or { return }
	if p.interrupted(task.as_map()) { p.record(task)! }
}

// Recovery can reschedule a timed-out attempt without incrementing its
// counter. A later cancellation of that queued retry is outside this lease.
fn (p RoomPhase) interrupted(latest map[string]json2.Any) bool {
	if str_field(latest, 'status') != 'aborted' || str_field(latest, 'actor') != p.actor
		|| field(latest, 'attempt').int() != p.attempt {
		return false
	}
	at := str_field(latest, 'updatedAt')
	if at.len != 24 || at < p.claimed_at { return false }
	cancelled := time.parse_iso8601(at) or { return false }
	return cancelled.unix_milli() < p.lease_until
}

fn (p RoomPhase) fail(retryable bool) ! {
	task := durable.fail(p.root, p.product, p.actor, p.id, p.task_id, p.lease, retryable, retire: retire_job) or {
		p.record_abort()!
		return err
	}
	p.record(task)!
}

fn (p RoomPhase) model_failed(failure ModelFailure, hooks durable.GenerationHooks) ! {
	task := durable.model_failed(p.root, p.product, p.actor, p.id, p.task_id, p.lease, failure, hooks) or {
		p.record_abort()!
		return err
	}
	p.record(task)!
}
