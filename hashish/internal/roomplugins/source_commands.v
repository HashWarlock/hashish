module roomplugins

import crypto.rand as cryptorand
import hashish.internal.model
import json2

fn source_arguments(name string, args json2.Any) ! {
	fields := args.as_map()
	mut allowed := []string{}
	match name {
		'lookUp', 'add' {
			allowed = ['source', 'base']
			if !source_safe_text(source_key(args)) || ('base' in fields && !source_safe_text(source_text(args, 'base'))) {
				return error(source_invalid)
			}
		}
		'cancel', 'install' {
			allowed = ['ticket']
			if source_text(args, 'ticket').len !in 1 .. 65 { return error(source_invalid) }
		}
		'removeSource', 'retrySource', 'update' {
			allowed = ['source']
			if (name != 'update' || 'source' in fields) && !source_safe_text(source_key(args)) {
				return error(source_invalid)
			}
		}
		'setAutomatic' {
			allowed = ['on']
			if source_value(args, 'on') !is bool { return error(source_invalid) }
		}
		'list', 'checkUpdates' {}
		else { return error(source_invalid) }
	}
	if name in ['add', 'install'] {
		allowed << 'turnOn'
		source_names(source_value(args, 'turnOn'))!
	}
	if fields.keys().any(it !in allowed) { return error(source_invalid) }
}

// Only commands belong at the owner boundary. Never accept a client
// supplied list, grant, stage result, timestamp or submit acknowledgement.
pub fn (h SourceControl) call(name string, text string) !i64 {
	args := source_body(text)!
	source_arguments(name, args)!
	mut s := h.desk
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.live() || !s.ready || s.jobs.len >= 256 || s.queue.len >= 512 || s.pending.len >= 256 {
		return error(source_unavailable)
	}
	key := source_key(args)
	if name in ['removeSource', 'retrySource', 'update'] && key != '' && key !in s.current {
		return error('control: no such plugin source is listed')
	}
	if name == 'setAutomatic' {
		if s.override !is json2.Null {
			return error('control: pi.json sets the update checks (${source_text(s.override, 'setIn')}): edit the file')
		}
		s.persist(SourceSchedule{ ...s.saved, automatic: source_flag(args, 'on') })!
	}
	mut job := s.begin(name, args)
	id := job.id
	match name {
		'lookUp', 'add' {
			mut request := args.as_map().clone()
			request.delete('turnOn')
			s.emit(id, 'request', request, json2.null)
		}
		'cancel' {
			s.drop(source_text(args, 'ticket'))
			s.finish(id, map[string]json2.Any{})
		}
		'install' {
			token := source_text(args, 'ticket')
			ticket := s.tickets[token] or {
				s.finish(id, source_problem('refused', source_gone))
				return id
			}
			// Take before queuing. Expiry and close cannot discard it twice.
			s.tickets.delete(token)
			s.install(mut job, ticket.copy)
		}
		'removeSource' {
			row := s.current[key] or { return error(source_unavailable) }
			job.target = SourceTarget{row, json2.null}
			job.needed = s.needed_by(row)
			s.submit(job, [json2.Any({
				'kind':     json2.Any('remove')
				'source':   key
				'revision': source_value(row, 'revision')
			})])
		}
		'retrySource' {
			row := s.current[key] or { return error(source_unavailable) }
			if key in s.following {
				s.reject(id, 'Source reconciliation already running')
			} else {
				s.follow_source(mut job, row)
			}
		}
		'update' {
			for row in s.rows {
				if key != '' && key != source_key(row) { continue }
				if target := s.target(row, key != '') { job.remaining << target }
			}
			s.next_update(mut job)
		}
		'list' { s.finish(id, json2.Any(s.list())) }
		'checkUpdates' { s.check_updates(id) }
		'setAutomatic' { s.finish(id, map[string]json2.Any{}) }
		else { s.reject(id, source_invalid) }
	}
	return id
}

fn (mut s SourceDesk) fetch(job &SourceJob) {
	mut args := {
		'request': source_value(job.target.row, 'request')
	}
	if job.target.to !is json2.Null { args['target'] = job.target.to }
	if job.method !in ['lookUp', 'add'] { s.mark(job, source_key(job.target.row), 'fetching') }
	s.emit(job.id, 'stage', args, json2.null)
}

fn (mut s SourceDesk) requested(mut job SourceJob, reply json2.Any) {
	if source_kind(reply) != 'request' {
		s.finish(job.id, source_refusal(reply))
		return
	}
	key := source_key(reply)
	if !source_request_matches(key, source_text(reply, 'request')) {
		s.finish(job.id, source_problem('refused', 'Invalid plugin source'))
	} else if key in s.current {
		s.finish(job.id, {
			'kind':   json2.Any('listed')
			'source': key
		})
	} else {
		job.target = SourceTarget{reply, json2.null}
		s.fetch(job)
	}
}

fn source_refusal(reply json2.Any) json2.Any {
	why := source_text(reply, 'why')
	if source_kind(reply) in ['refused', 'failed'] && source_safe_text(why) {
		return source_problem(source_kind(reply), why)
	}
	return source_problem('failed', 'Source operation unavailable')
}

fn (mut s SourceDesk) offer(job &SourceJob, copy json2.Any) {
	for id in s.tickets.keys() {
		if source_key(s.tickets[id].copy) == source_key(copy) { s.drop(id) }
	}
	token := cryptorand.bytes(24) or {
		s.discard(copy)
		s.reject(job.id, source_unavailable)
		return
	}
	id := token.hex()
	if s.tickets.len >= 256 || id in s.tickets {
		s.discard(copy)
		s.reject(job.id, source_unavailable)
		return
	}
	s.tickets[id] = SourceTicket{s.now, copy}
	s.finish(job.id, s.preview(id, copy))
}

fn (mut s SourceDesk) install(mut job SourceJob, copy json2.Any) {
	job.turn_on = model.string_list(job.args.as_map(), 'turnOn')
	job.offered = model.string_list(copy.as_map(), 'offered')
	not_offered := job.turn_on.filter(it !in job.offered)
	if not_offered.len > 0 {
		s.discard(copy)
		s.finish(job.id, source_problem('refused', "${not_offered.join(', ')} can't be turned on with this install"))
		return
	}
	job.copies << copy
	s.submit(job, [json2.Any({
		'kind':   json2.Any('add')
		'staged': copy
		'turnOn': model.strings_any(job.turn_on)
	})])
}

fn source_outcome(row json2.Any, result json2.Any) json2.Any {
	return {
		'source':  source_value(row, 'source')
		'label':   source_value(row, 'label')
		'outcome': result
	}
}

fn changes_answer(changes []json2.Any, needed []json2.Any, reply json2.Any) json2.Any {
	mut rollout := source_value(reply, 'rollout')
	if rollout is json2.Null {
		rollout = json2.Any({
			'kind': json2.Any('none')
		})
	}
	return {
		'kind':          json2.Any('changed')
		'sources':       changes
		'neededBy':      needed
		'rollout':       rollout
		'restartNeeded': source_flag(reply, 'restartNeeded')
	}
}

fn (mut s SourceDesk) next_update(mut job SourceJob) {
	if job.remaining.len > 0 {
		job.target = job.remaining[0]
		job.remaining.delete(0)
		s.fetch(job)
		return
	}
	if job.copies.len == 0 {
		s.finish(job.id, changes_answer(job.early, [], json2.null))
		return
	}
	mut changes := []json2.Any{}
	for staged in job.copies {
		changes << json2.Any({
			'kind':   json2.Any('update')
			'staged': staged
		})
	}
	s.submit(job, changes)
}

fn (mut s SourceDesk) reconcile(row json2.Any) {
	mut job := s.begin('reconcile', json2.null)
	s.follow_source(mut job, row)
}

fn (mut s SourceDesk) follow_source(mut job SourceJob, row json2.Any) {
	job.target = SourceTarget{row, source_value(row, 'wanted')}
	s.following[source_key(row)] = true
	if !can_retry_source(row) {
		why := if source_flag(row, 'admitted') {
			source_text(row, 'label') + ' runs what its list asks: nothing to retry (an update installs a newer version)'
		} else {
			'Not allowed by device policy'
		}
		s.finish(job.id, changes_answer([source_outcome(row, source_problem('refused', why))], [], json2.null))
	} else if need_source_copy(row) {
		s.fetch(job)
	} else {
		s.submit_follow(job)
	}
}

fn (mut s SourceDesk) submit_follow(job &SourceJob) {
	row := job.target.row
	mut change := {
		'kind':     json2.Any('follow')
		'source':   source_value(row, 'source')
		'revision': source_value(row, 'revision')
	}
	if job.copies.len == 1 { change['staged'] = job.copies[0] }
	s.submit(job, [json2.Any(change)])
}

fn (mut s SourceDesk) staged(mut job SourceJob, reply json2.Any) {
	s.clear_steps(job)
	has_copy := source_kind(reply) == 'staged'
	valid := has_copy && valid_staged_source(reply) && job.target.accepts(reply)
	if has_copy && !valid { s.discard(reply) }
	row := job.target.row
	match job.method {
		'lookUp', 'add' {
			if !valid {
				s.finish(job.id, source_refusal(reply))
			} else if job.method == 'lookUp' {
				s.offer(job, reply)
			} else {
				s.install(mut job, reply)
			}
		}
		'update' {
			if !has_copy || !valid_staged_source(reply) {
				job.early << source_outcome(row, source_refusal(reply))
			} else {
				match job.target.update_action(reply) {
					2 {
						if valid { s.discard(reply) }
						why := source_text(row, 'label') + ' changed since its update was chosen: check again'
						job.early << source_outcome(row, source_problem('refused', why))
					}
					1 { job.copies << reply }
					else { s.discard(reply) }
				}
			}
			s.next_update(mut job)
		}
		'retrySource', 'reconcile' {
			if !job.allow_follow(valid) {
				s.finish(job.id, changes_answer([source_outcome(row, source_refusal(reply))], [], json2.null))
				return
			}
			if valid { job.copies << reply }
			s.submit_follow(job)
		}
		else { s.reject(job.id, source_invalid) }
	}
}
