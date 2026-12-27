module durable

// A conversation worker is separate from the foreground run. Both use
// the same short publication gate and hold the writer lease until drained.
import hashish.internal.contracts
import hashish.internal.model { ModelDeferred, digest, encode, field, str_field, valid_uuid }
import json2
import rand
import time

fn (mut r TurnRunner) schedule_threshold() ! {
	cfg := r.bindings.host.compaction or { return }
	mode, _ := r.state.compact_plan(cfg,false)!
	if mode == 0 { return }
	r.publish('compact',{'requestId':json2.Any(rand.uuid_v4()),'focus':'','reason':'threshold'})!
}

pub fn (s TurnSession) request_summary(request_id string, focus string) !json2.Any {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || !r.bindings.allowed() || r.bindings.host.compaction == none { return error(turn_invalid) }
	for previous in r.state.finished {
		if previous.request == request_id {
			if previous.reason != 'manual' || previous.focus != focus { return error(turn_invalid) }
			return previous.view()
		}
	}
	q := r.state.summary
	if q.active() {
		if q.reason == 'manual' && q.request == request_id && q.focus == focus { return q.view() }
		return error(turn_invalid)
	}
	r.publish('compact',{'requestId':json2.Any(request_id),'focus':focus,'reason':'manual'})!
	return r.state.summary.view()
}

fn (r &TurnRunner) job_scope(q TurnSummary, slot string) !string {
	if !valid_uuid(slot) || !valid_uuid(q.request) { return error(turn_invalid) }
	o := r.store.owner
	return digest(json2.Any([json2.Any('turn-summary-v1'),json2.Any(o.root),json2.Any(o.name),
		json2.Any(o.label),r.bindings.manifest,json2.Any(q.id),json2.Any(q.request),json2.Any(slot)]))[7..]
}

fn (r &TurnRunner) retire(q TurnSummary) {
	if q.ticket == '' { return }
	driver := r.driver or { return }
	scope := r.job_scope(q,q.ticket) or { return }
	driver.erase(scope) or {}
}

fn (s TurnSession) control_turn(op string, value json2.Any) !json2.Any {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || !r.bindings.allowed() { return error(turn_invalid) }
	previous := r.state.summary
	r.publish(op,value)!
	if r.state.summary.ticket != previous.ticket { r.retire(previous) }
	return r.state.view()
}

pub fn (s TurnSession) abort_turn(run_id i64) !json2.Any {
	return s.control_turn('abort',run_id)!
}

pub fn (s TurnSession) abort_summary(request_id string) !json2.Any {
	return s.control_turn('stopSummary',request_id)!
}

// A foreground handoff is also a reset. Explicit resets require idle.
pub fn (s TurnSession) reset_context(content string) !json2.Any {
	return s.control_turn('reset',content)!
}

fn (cfg TurnCompaction) start_frame(q TurnSummary) !string {
	selection := q.selection()!.as_map()
	source := compaction_serialize_conversation(field(selection,'messages').as_array())!
	extra := if q.focus == '' { '' } else { '\n\nAdditional focus: ' + q.focus }
	frame := encode({
		'protocol':json2.Any(1)
		'kind':'tool'
		'name':cfg.provider
		'input':{
			'requestId':json2.Any(q.request)
			'modelId':cfg.model_id
			'prompt':summary_instructions + extra
			'context':{
				'system':json2.Any(summary_system_prompt)
				'transcript':source
				'maxTokens':q.plan.max_tokens
				'firstKept':q.plan.first_kept
				'tail':q.plan.tail
			}
		}
	})
	if frame.len > jsonl_request_bytes { return error(turn_invalid) }
	return frame
}

fn (r &TurnRunner) poll_frame(cfg TurnCompaction, driver TurnSummaryDriver, q TurnSummary) !string {
	mut control := {'requestId':json2.Any(q.request)}
	if cfg.deferred_api != '' {
		control['handle'] = driver.load(cfg,r.job_scope(q,q.ticket)!)!
	} else if q.ticket != '' { return error(turn_invalid) }
	frame := encode({'protocol':json2.Any(1),'kind':'tool','name':cfg.provider,'poll':control})
	if !contracts.handle_frame(true,frame.len) { return error(turn_invalid) }
	return frame
}

struct SummaryReply {
	result json2.Any
	secret string
	reports int
}

fn (r &TurnRunner) drive_summary(cfg TurnCompaction, q TurnSummary, phase int) !SummaryReply {
	if phase == 1 {
		mut failures := []string{}
		result := cfg.choose_summary(r.bindings,q,mut failures)!
		return SummaryReply{result:result,reports:failures.len}
	}
	driver := r.driver or { return error(turn_invalid) }
	frame := if phase == 2 { cfg.start_frame(q)! } else { r.poll_frame(cfg,driver,q)! }
	if !r.bindings.allowed() { return error(turn_invalid) }
	raw := cfg.invoke(frame)!
	value := driver.decode(cfg,raw) or {
		if err is ModelDeferred {
			if !contracts.poll_available(q.polls + int(phase == 3),cfg.max_polls) {
				return SummaryReply{result:json2.Any({'kind':json2.Any('failed')})}
			}
			slot := if err.private_job == '' { '' } else { rand.uuid_v4() }
			return SummaryReply{
				result:json2.Any({'kind':json2.Any('wait'),'delayMs':err.poll_after_ms,'ticket':slot})
				secret:err.private_job
			}
		}
		return error(turn_invalid)
	}
	return SummaryReply{result:value}
}

fn (mut r TurnRunner) begin_summary_step(cfg TurnCompaction) !(TurnSummary,int,TurnObservation) {
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || r.summary_busy || !r.bindings.allowed() { return error(turn_invalid) }
	r.summary_busy = true
	q := r.state.summary
	phase := contracts.turn_summary_dispatch(q.route(),time.now().unix_milli(),q.due,q.polls,cfg.max_polls,true)
	if phase == 0 { return q,phase,TurnObservation{} }
	return q,phase,r.signals.invocation(r.state,true,false)
}

fn (mut r TurnRunner) end_summary_step(obs TurnObservation, publishing bool) {
	r.gate.lock()
	defer { r.gate.unlock() }
	if !publishing && obs.span != none {
		interrupted := r.closing || r.state.summary.id != obs.id || !r.state.summary.active()
		r.signals.rejected_step(obs,interrupted,false)
	}
	r.summary_busy = false
	r.release_if_ready()
}

// Advance at most one checkpoint. An early poll is a read-only no-op.
// A deferred reply stores the private handle first. Only after publication
// can we retire the old slot. An uncertain storage failure leaves the new
// slot intact for recovery.
pub fn (s TurnSession) step_summary() !json2.Any {
	mut r := s.owner
	cfg := r.bindings.host.compaction or { return error(turn_invalid) }
	q,phase,obs := r.begin_summary_step(cfg)!
	mut publishing := false
	defer { r.end_summary_step(obs,publishing) }
	if phase == 0 { return json2.null }
	reply := r.drive_summary(cfg,q,phase) or { return error(turn_invalid) }
	r.gate.lock()
	defer { r.gate.unlock() }
	for _ in 0 .. reply.reports { r.signals.report(obs,'extension_error') }
	current := r.state.summary
	same := current.id == q.id && current.phase == q.phase && current.polls == q.polls
	if !contracts.turn_summary_publish(!r.closing,!r.closing && r.bindings.allowed(),same,phase,
		q.owner,r.state.run) { return error(turn_invalid) }
	slot := str_field(reply.result.as_map(),'ticket')
	if reply.secret != '' {
		driver := r.driver or { return error(turn_invalid) }
		driver.store(r.job_scope(q,slot)!,reply.secret) or { return error(turn_invalid) }
	}
	if !r.bindings.allowed() {
		if slot != '' { r.retire(TurnSummary{...q,ticket:slot}) }
		return error(turn_invalid)
	}
	publishing = true
	r.publish_observed('summary',{'requestId':json2.Any(q.request),'at':time.now().unix_milli(),'result':reply.result},obs) or {
		if !r.closing && slot != '' { r.retire(TurnSummary{...q,ticket:slot}) }
		return error(turn_invalid)
	}
	if current.ticket != r.state.summary.ticket { r.retire(current) }
	return r.state.summary.view()
}
