module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, parse_json, str_field, valid_digest, valid_uuid }
import json2
import rand

const job_scope = 'vroom:jobs:v1'
const job_phases = ['', 'pending', 'running', 'stopped', 'finishing', 'blocked']

// One host owns the writers' lock. The manifest binds run order and the
// local shape digest. Arguments, state and outcome are immutable JSON text.
struct JobRow {
	id          string
	version     i64
	fingerprint string
	shape       string
	key         ?string
	args        string
	promise     &JobPromise
mut:
	phase    int
	restarts int
	failures int
	marked   bool
	state    string
	outcome  string
	// Dispatch state belongs to this host only.
	ticket     i64
	resuming   bool
	delay_step int
	due        i64
}

fn (r JobRow) wire() !json2.Any {
	if r.phase !in 1 .. 6 { return error(job_invalid) }
	mut data := {
		'version':        json2.Any(r.version)
		'fingerprint':    r.fingerprint
		'args':           parse_json(r.args)!
		'phase':          job_phases[r.phase]
		'restarts':       r.restarts
		'finishFailures': r.failures
	}
	if name := r.key { data['key'] = name }
	if r.marked { data['abort'] = true }
	if r.phase == 5 { data['blocked'] = 'finish_failed' }
	if r.outcome != '' { data['outcome'] = parse_json(r.outcome)! }
	return data
}

fn job_index(rows []JobRow, id string) int {
	for i, row in rows {
		if row.id == id { return i }
	}
	return -1
}

fn (r JobRow) compatible(def JobDefinition) bool {
	return r.version == def.version && r.fingerprint == def.fingerprint && r.shape == def.digest
}

fn (r JobRow) payload() !map[string]json2.Any {
	mut data := {
		'id':   json2.Any(r.id)
		'args': parse_json(r.args)!
	}
	if r.state != '' { data['state'] = parse_json(r.state)! }
	return data
}

fn (r JobRow) entry(def JobDefinition) !json2.Any {
	if !contracts.job_visible(r.phase, r.compatible(def)) {
		return {
			'id':      json2.Any(r.id)
			'version': r.version
			'phase':   'blocked'
			'reason':  if r.phase == 6 { 'version' } else { 'finish_failed' }
		}
	}
	mut data := r.payload()!
	data['version'] = r.version
	data['phase'] = if r.phase == 4 { 'finishing' } else { 'running' }
	if name := r.key { data['key'] = name }
	return data
}

fn (r JobRow) answer() !json2.Any {
	if r.phase != 4 || r.outcome == '' { return error(job_invalid) }
	mut data := r.payload()!
	outcome := parse_json(r.outcome)!
	for name, value in outcome.as_map() { data[name] = value }
	return data
}

// Compare only durable fields. A new invocation token and retry deadline
// are private to one process and must never create spurious revisions.
fn (row JobRow) same_record(old JobRow) bool {
	return row.phase == old.phase && row.restarts == old.restarts && row.failures == old.failures
		&& row.marked == old.marked && row.outcome == old.outcome
}

fn (mut host JobOwner) publish(rows []JobRow) ! {
	if host.closed { return error(job_closed) }
	if host.def.resume != '' {
		mut put := map[string]json2.Any{}
		mut remove := []string{}
		if rows.map(it.id) != host.rows.map(it.id) {
			mut order := []json2.Any{cap: rows.len}
			for row in rows {
				order << json2.Any({
					'id':    json2.Any(row.id)
					'shape': row.shape
					'state': row.state != ''
				})
			}
			put['order'] = order
			for old in host.rows {
				if job_index(rows, old.id) >= 0 { continue }
				remove << 'chord.jobs/' + old.id
				if old.state != '' { remove << 'chord.job-states/' + old.id }
			}
		}
		for row in rows {
			i := job_index(host.rows, row.id)
			if i < 0 || !row.same_record(host.rows[i]) {
				put['chord.jobs/' + row.id] = row.wire()!
			}
			if row.state != '' && (i < 0 || row.state != host.rows[i].state) {
				put['chord.job-states/' + row.id] = parse_json(row.state)!
			}
		}
		if put.len + remove.len > 0 {
			fingerprint := digest(json2.Any({
				'put':    json2.Any(put)
				'remove': remove.map(json2.Any(it))
			}))
			commit_result := chord.commit(host.root, job_scope, host.address, host.revision, rand.uuid_v4(),
				fingerprint, put, remove)!
			host.revision = commit_result.revision
		}
	}
	host.rows = rows.clone()
}

fn job_check_outcome(value json2.Any, restarts int) ! {
	if value !is map[string]json2.Any { return error(job_corrupt) }
	data := value.as_map()
	if data.len != 2 { return error(job_corrupt) }
	if str_field(data, 'kind') == 'done' && 'result' in data && restarts < 5 { return }
	if str_field(data, 'kind') != 'failed' { return error(job_corrupt) }
	reason := field(data, 'error')
	if reason !is map[string]json2.Any { return error(job_corrupt) }
	info := reason.as_map()
	if info.len != 2 { return error(job_corrupt) }
	if restarts == 5 {
		if str_field(info, 'kind') != 'restart_limit' { return error(job_corrupt) }
		job_integer(field(info, 'restarts'), 5, 5)!
		return
	}
	if str_field(info, 'kind') == 'aborted' && str_field(info, 'reason') in ['abort', 'restart'] {
		return
	}
	if str_field(info, 'kind') == 'threw' && digest(value) == digest(parse_json(job_threw)!) {
		return
	}
	return error(job_corrupt)
}

fn job_key(name string) bool {
	return name.len <= 256 && !name.bytes().any(it < 32 || it == 127)
}

fn job_read_row(def JobDefinition, docs map[string]json2.Any, meta json2.Any) !JobRow {
	if meta !is map[string]json2.Any { return error(job_corrupt) }
	index := meta.as_map()
	id := str_field(index, 'id')
	shape := str_field(index, 'shape')
	if index.len != 3 || !valid_uuid(id) || !valid_digest(shape) || field(index, 'state') !is bool {
		return error(job_corrupt)
	}
	raw := docs['chord.jobs/' + id] or { return error(job_corrupt) }
	if raw !is map[string]json2.Any { return error(job_corrupt) }
	data := raw.as_map()
	query_keys(data, ['version', 'fingerprint', 'key', 'args', 'phase', 'restarts', 'finishFailures',
		'abort', 'blocked', 'outcome'])!
	version := job_integer(field(data, 'version'), 1, jsonl_safe_max)!
	fp := str_field(data, 'fingerprint')
	if fp.len != 16 || !fp.bytes().all(it.is_hex_digit()) { return error(job_corrupt) }
	mut name := ?string(none)
	if key := data['key'] {
		if key !is string || !job_key(key.str()) { return error(job_corrupt) }
		name = key.str()
	}
	phase := job_phases.index(str_field(data, 'phase'))
	if phase < 1 || 'args' !in data { return error(job_corrupt) }
	restarts := int(job_integer(field(data, 'restarts'), 0, 5)!)
	failures := int(job_integer(field(data, 'finishFailures'), 0, 4)!)
	if (phase < 4 && (restarts >= 5 || failures != 0)) || (phase >= 4) != ('outcome' in data)
		|| (phase == 5) != ('blocked' in data) || (phase == 5 && str_field(data, 'blocked') != 'finish_failed') {
		return error(job_corrupt)
	}
	if marker := data['abort'] {
		if marker !is bool || !marker.bool() { return error(job_corrupt) }
	}
	has_state := 'chord.job-states/' + id in docs
	if has_state != field(index, 'state').bool() { return error(job_corrupt) }
	mut record := JobRow{
		id:          id
		version:     version
		fingerprint: fp
		shape:       shape
		key:         name
		args:        encode(field(data, 'args'))
		promise:     &JobPromise{}
		phase:       phase
		restarts:    restarts
		failures:    failures
		marked:      'abort' in data
	}
	if !record.compatible(def) {
		// A version-blocked row keeps only a marker for retiring its state.
		// The old document stays untouched and cannot become an input.
		if has_state { record.state = 'opaque' }
		return record
	}
	def.arguments(record.args)!
	if state := def.state {
		if !has_state { return error(job_corrupt) }
		record.state = state.checked(docs['chord.job-states/' + id]!)!
		if record.state.len > 65536 { return error(job_corrupt) }
	} else if has_state {
		return error(job_corrupt)
	}
	if result := data['outcome'] {
		job_check_outcome(result, restarts)!
		record.outcome = encode(result)
		if record.outcome.len > 131072 { return error(job_corrupt) }
	}
	return record
}

fn (mut host JobOwner) restore() ! {
	head := chord.read(host.root, job_scope, host.address)!
	host.revision = head.revision
	if head.revision == 0 { return }
	manifest := head.docs['order'] or { return error(job_corrupt) }
	if manifest !is []json2.Any || manifest.as_array().len > 64 { return error(job_corrupt) }
	mut seen := map[string]bool{}
	mut expected := 1
	for meta in manifest.as_array() {
		row := job_read_row(host.def, head.docs, meta)!
		if job_index(host.rows, row.id) >= 0 { return error(job_corrupt) }
		if name := row.key {
			if name in seen { return error(job_corrupt) }
			seen[name] = true
		}
		if row.state != '' { expected++ }
		expected++
		host.rows << row
	}
	if head.docs.len != expected { return error(job_corrupt) }
	mut rows := host.rows.clone()
	for mut row in rows {
		action, count := contracts.job_restore(row.phase, row.restarts, row.compatible(host.def))
		row.restarts = count
		if action == 6 {
			// No write-back. A matching host can still read the original phase.
			row.phase = 6
			host.rows[job_index(host.rows, row.id)].phase = 6
			continue
		}
		if action == 7 {
			row.phase = 4
			row.outcome = job_interrupted
			host.report('job_interrupted', row.id)
			continue
		}
		row.phase = action
		row.resuming = action == 1
	}
	// All restored rows and reservations must validate before recovery writes.
	host.publish(rows)!
}
