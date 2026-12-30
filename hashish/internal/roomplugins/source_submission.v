module roomplugins

import hashish.internal.model
import json2

fn (mut s SourceDesk) mark(job &SourceJob, key string, step string) {
	s.steps[key] = step
	s.marked[key] = job.id
}

fn (mut s SourceDesk) clear_steps(job &SourceJob) {
	for key in s.marked.keys() {
		if s.marked[key] != job.id { continue }
		s.marked.delete(key)
		s.steps.delete(key)
	}
}

fn (mut s SourceDesk) submit(job &SourceJob, changes []json2.Any) {
	s.emit(job.id, 'submit', json2.Any(changes), json2.null)
}

// Check again when a queued batch reaches the front of the mutation
// lane. The base still owns the final atomic comparison and commit.
fn (s &SourceDesk) still_current(job &SourceJob) bool {
	if !s.ready { return false }
	if job.method in ['install', 'add'] { return source_key(job.copies[0]) !in s.current }
	if job.method == 'update' {
		for copy in job.copies {
			row := s.current[source_key(copy)] or { return false }
			if !source_flag(row, 'admitted') || source_flag(row, 'pinned') { return false }
			target := SourceTarget{row, json2.null}
			if target.update_action(copy) != 1 { return false }
		}
		return true
	}
	before := job.target.row
	row := s.current[source_key(before)] or { return false }
	return same_source_field(before, row, 'revision') && same_source_field(before, row, 'generation')
		&& same_source_field(before, row, 'request') && (job.method == 'removeSource'
		|| source_flag(row, 'admitted'))
}

fn (mut s SourceDesk) start_submit(job &SourceJob) bool {
	if !s.still_current(job) {
		for copy in job.copies { s.discard(copy) }
		s.reject(job.id, 'Source changed while waiting for publication')
		return false
	}
	if job.method in ['retrySource', 'reconcile', 'removeSource'] {
		row := job.target.row
		removing := job.method == 'removeSource' || source_text(row, 'case') == 'dropped'
		s.mark(job, source_key(row), if removing { 'removing' } else { 'publishing' })
	} else {
		for copy in job.copies {
			s.mark(job, source_key(copy), if job.method == 'update' {
				'publishing'
			} else {
				'installing'
			})
		}
	}
	return true
}

fn source_installed(copy json2.Any, reply json2.Any) json2.Any {
	changes := source_list(reply, 'changes')
	if changes.len == 0 {
		return source_problem('failed', source_text(copy, 'label') + ': nothing was submitted')
	}
	if changes.len != 1 || source_key(changes[0]) != source_key(copy) {
		return source_problem('failed', 'Unexpected installation result')
	}
	outcome := source_value(changes[0], 'outcome')
	if source_kind(outcome) !in ['installed', 'pending'] { return source_refusal(outcome) }
	if source_kind(outcome) == 'installed' && !same_source_artifact(source_value(copy, 'artifact'),
		source_value(outcome, 'artifact')) {
		return source_problem('failed', 'Unexpected installed artifact')
	}
	mut plugins := []string{}
	for p in source_list(copy, 'plugins') {
		plugins << source_text(source_value(p, 'manifest'), 'name')
	}
	return {
		'kind':          json2.Any('installed')
		'source':        source_value(copy, 'source')
		'label':         source_value(copy, 'label')
		'outcome':       outcome
		'plugins':       model.strings_any(plugins)
		'rollout':       source_value(reply, 'rollout')
		'switched':      json2.null
		'restartNeeded': source_flag(reply, 'restartNeeded')
	}
}

fn (mut s SourceDesk) submitted(mut job SourceJob, reply json2.Any) {
	s.clear_steps(job)
	if job.method in ['install', 'add'] {
		job.answer = source_installed(job.copies[0], reply)
		if s.allow_switch(job) {
			s.emit(job.id, 'switch', {
				'kind':    json2.Any('switch')
				'request': json2.Any({
					'plugins': json2.Any(model.strings_any(job.turn_on))
					'on':      true
				})
			}, json2.null)
			return
		}
		s.finish(job.id, job.answer)
		return
	}
	supplied := source_list(reply, 'changes')
	if supplied.len == 0 {
		s.reject(job.id, 'Source submission was not confirmed')
		return
	}
	mut changes := job.early.clone()
	mut needed := []json2.Any{}
	for row in supplied {
		outcome := source_value(row, 'outcome')
		changes << source_outcome(row, outcome)
		if source_kind(outcome) == 'removed' && source_key(row) == source_key(job.target.row) {
			needed = job.needed.clone()
		}
	}
	s.finish(job.id, changes_answer(changes, needed, reply))
}
