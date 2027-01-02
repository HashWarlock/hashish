module durable

// Format 1 encoding and prefix admission follow Pi JsonlStorage.commit.
// See docs/vroom/PI-LICENSE. Planning never touches the source directory.
// Receipts are prospective until a caller durably publishes the plan.
import hashish.internal.contracts
import hashish.internal.model { field, jsonl_store_name, parse_json, str_field }
import json2

const invalid_commit = 'Invalid Durable commit request'
const refused_commit = 'Durable commit refused. No copy was published.'

pub struct JsonlCommit {
	appended map[string]string
	sidecars []string
pub:
	files     map[string]string
	previous  i64
	requested int
	stored    int
	refused   bool
	receipts  []json2.Any
}

// The decoder uses floating point. Inspect key positions in the already
// validated request so 0.999999999999999999 cannot satisfy sequence 1.
// A write is under batches (depth 4) or prepared writes (depth 3). Keep
// document values, Chord literals and application data free to use decimals.
// Chord applyBatch places the write at depth 5 and a primary row's
// Durable record at depth 7. Guard both the index and the source record.
fn check_commit_numbers(text string, write_depth int) ! {
	check_record_numbers(text, write_depth, write_depth == 5)!
}

// Chord rows appear at depth 5 in applyBatch and depth 3 in an archive.
// Memory prepare also uses depth 3, with a different record shape.
fn check_record_numbers(text string, write_depth int, chord_rows bool) ! {
	mut keys := []string{len: 9}
	mut depth := 0
	mut start := -1
	mut end := -1
	mut escaped := false
	for i, c in text {
		if escaped {
			escaped = false
		} else if c == `"` {
			if start > end { end = i } else { start = i }
		} else if start > end {
			escaped = c == `\\`
		} else if c in [`{`, `[`] {
			depth++
		} else if c in [`}`, `]`] {
			depth--
		} else if c == `:` && depth < keys.len {
			key := text[start + 1..end]
			keys[depth] = if key.contains('\\') {
				json2.decode[string](text[start..end + 1], strict: true) or { return error(invalid_commit) }
			} else { key }
		} else if c == `.` || (c in [`E`, `e`] && i > 0 && text[i - 1].is_digit()) {
			if chord_rows && ((depth == write_depth + 1 && keys[write_depth] in ['row', 'record'])
				|| (depth == write_depth + 2 && keys[depth - 1] == 'record'
				&& keys[depth] in ['id', 'head', 'conversationId', 'taskId'])
				|| (depth == write_depth + 3 && keys[depth - 2] == 'record'
				&& keys[depth - 1] in ['parent', 'owner'] && keys[depth] in ['conversationId', 'taskId', 'at'])) {
				return error(invalid_commit)
			}
			if depth <= write_depth || (write_depth == 0 && depth == 1 && keys[depth] in ['createdAt', 'retiredAt'])
				|| (depth == write_depth + 1 && keys[depth] in ['id', 'at', 'version', 'conversationId', 'taskId', 'head'])
				|| (depth == write_depth + 2 && keys[depth - 1] in ['scope', 'parent', 'owner']
				&& keys[depth] in ['conversationId', 'taskId', 'at']) {
				return error(invalid_commit)
			}
		}
	}
}

fn commit_request(text string) !map[string]json2.Any {
	return bounded_commit_request(text, jsonl_request_bytes)
}

fn bounded_commit_request(text string, limit int) !map[string]json2.Any {
	count := json_members_bounded(text, true, limit) or { return error(invalid_commit) }
	data := parse_json(text) or { return error(invalid_commit) }
	if data !is map[string]json2.Any { return error(invalid_commit) }
	request := data.as_map()
	if request.len != 2 || !jsonl_integer(request, 'expectedSequence', 0)
		|| field(request, 'batches') !is []json2.Any {
		return error(invalid_commit)
	}
	mut budget := JsonlBudget{ bytes: limit }
	if !budget.accepts(data, 0) || budget.members != count { return error(invalid_commit) }
	check_commit_numbers(text, 4)!
	return request
}

// Main records contain inline writes and references. The ordinal counts
// only sidecars across the whole batch, including repeated task writes.
struct JsonlBatch {
	seq i64
mut:
	ordinal int
	marker  []json2.Any
	parts   map[string][]string
	size    int
}

fn (mut b JsonlBatch) add_line(name string, record map[string]json2.Any) ! {
	if !jsonl_store_name(name) { return error(invalid_commit) }
	line := jsonl_line(record)!
	if line.len > recovery_max_bytes - b.size { return error(recovery_limit) }
	b.size += line.len
	b.parts[name] << line
	if b.parts.len > 256 { return error(recovery_limit) }
}

fn (mut b JsonlBatch) sidecar(reference map[string]json2.Any, payload map[string]json2.Any) ! {
	b.add_line(recovery_file(reference), {
		'format':  json2.Any(1)
		'type':    'record'
		'seq':     b.seq
		'ordinal': b.ordinal
		'payload': json2.Any(payload)
	})!
	b.marker << json2.Any(reference)
	b.ordinal++
}

fn (mut b JsonlBatch) write(raw json2.Any) ! {
	if raw !is map[string]json2.Any { return error(invalid_commit) }
	kind := str_field(raw, 'type')
	match kind {
		'conversation', 'entry', 'submission', 'task' {
			query_keys(raw, ['type', 'value'])!
			value := query_object(raw, 'value')!
			id := query_id(value, 'id')!
			if kind == 'task' && jsonl_task(value, false) {
				if id < 0 { return error(invalid_commit) }
				b.sidecar({
					'type':    json2.Any('task.sidecar')
					'id':      id
					'ordinal': b.ordinal
				}, {
					'type':  json2.Any('task')
					'value': json2.Any(value)
				})!
			} else {
				b.marker << json2.Any(raw)
			}
		}
		'document.retire' {
			query_keys(raw, ['type', 'id'])!
			b.marker << json2.Any(raw)
		}
		'document.create', 'document.change' {
			creating := kind == 'document.create'
			key := if creating { 'record' } else { 'id' }
			query_keys(raw, ['type', key, 'content'])!
			content := query_object(raw, 'content')!
			mut id := i64(0)
			if creating {
				record := query_object(raw, 'record')!
				jsonl_create_record(record)!
				if str_field(content, 'kind') != 'base' { return error(invalid_commit) }
				id = query_id(record, 'id')!
			} else {
				id = query_id(raw, 'id')!
			}
			if id < 0 { return error(invalid_commit) }
			b.sidecar({
				'type':    json2.Any(kind)
				key:       field(raw, key)
				'ordinal': b.ordinal
			}, {
				'type':    json2.Any('document')
				'id':      id
				'content': json2.Any(content)
			})!
		}
		else { return error(invalid_commit) }
	}
}

fn encode_jsonl_batch(writes []json2.Any, seq i64) !JsonlBatch {
	mut batch := JsonlBatch{ seq: seq }
	for write in writes { batch.write(write)! }
	batch.add_line('main.jsonl', {
		'format': json2.Any(1)
		'type':   'commit'
		'seq':    batch.seq
		'writes': json2.Any(batch.marker)
	})!
	return batch
}

fn (mut state JsonlState) prepare_batch(raw json2.Any, mut copies JsonlCopyBudget) !JsonlBatch {
	if raw !is []json2.Any { return error(invalid_commit) }
	writes := state.resolve_copies(raw.as_array(), mut copies)!
	batch := encode_jsonl_batch(writes, state.seq + 1)!
	// This state belongs to this planner alone. If the candidate fails,
	// abandon it and reconstruct the accepted prefix from its encoded lines.
	state.replay(writes, batch.seq)!
	return batch
}

// Build a clean, independently readable result for the accepted prefix.
// Reject torn inputs instead of implicitly discarding any original bytes.
pub fn plan_jsonl_commit(files map[string]string, text string) !JsonlCommit {
	return plan_batches(files, commit_request(text)!)!
}

fn plan_batches(files map[string]string, request map[string]json2.Any) !JsonlCommit {
	expected := field(request, 'expectedSequence').i64()
	batches := field(request, 'batches').as_array()
	source := recover_jsonl(files)!
	if !contracts.jsonl_can_commit(source.files == files, source.state.seq, expected, batches.len) {
		return error('Check the store, expected sequence and number of batches before committing.')
	}
	mut state := source.state
	mut copies := JsonlCopyBudget{}
	mut remaining := recovery_max_bytes - field(source.report.as_map(), 'inputBytes').int()
	mut fragments := map[string][]string{}
	mut receipts := []json2.Any{cap: batches.len}
	for i, raw in batches {
		batch := state.prepare_batch(raw, mut copies) or { break }
		if batch.size > remaining { return error(recovery_limit) }
		remaining -= batch.size
		for name, parts in batch.parts {
			fragments[name] << parts
			if fragments.len > 256 { return error(recovery_limit) }
		}
		receipts << json2.Any([json2.Any(i), json2.Any(batch.seq)])
	}
	mut appended := files.clone()
	for name, lines in fragments { appended[name] = (files[name] or { '' }) + lines.join('') }
	projected := recover_jsonl(appended)!
	if projected.state.seq != expected + receipts.len { return error(refused_commit) }
	return JsonlCommit{
		appended: appended
		sidecars: fragments.keys().filter(it != 'main.jsonl')
		files: projected.files
		previous: expected
		requested: batches.len
		stored: receipts.len
		refused: receipts.len != batches.len
		receipts: receipts
	}
}

// Publishing a partial result would surprise an operator. All requested
// batches must be present and recovery must already have converged.
pub fn (plan &JsonlCommit) verify_complete() ! {
	if plan.refused { return error(refused_commit) }
	reopened := recover_jsonl(plan.files)!
	stable := reopened.files == plan.files && reopened.state.seq == plan.previous + plan.stored
	if !contracts.jsonl_publishable(plan.requested, plan.stored, plan.refused, stable) {
		return error(refused_commit)
	}
}
