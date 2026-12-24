module durable

// Immutable reads over the committed projection. Pi's MemoryStorage updates
// the request index in write order, including replacements within one batch.
// See docs/vroom/PI-LICENSE.
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

const jsonl_query_error = 'Invalid Durable store query'
const jsonl_cursor_error = 'Invalid Durable scan cursor or order'
const jsonl_bad_fork = 'Unknown or invalid Durable conversation ancestry'
const jsonl_first = -jsonl_safe_max - 1
const jsonl_last = jsonl_safe_max + 1

struct JsonlLookup {
mut:
	commits  map[i64]i64
	requests map[string]i64
}

fn submission_key(conversation i64, request string) string {
	return encode([json2.Any(conversation), json2.Any(request)])
}

fn indexed_request(record map[string]json2.Any) ?string {
	if field(record, 'requestId') !is string || !jsonl_integer(record, 'conversationId', -jsonl_safe_max) {
		return none
	}
	return submission_key(field(record, 'conversationId').i64(), str_field(record, 'requestId'))
}

fn (mut index JsonlLookup) remember(kind string, value map[string]json2.Any, seq i64, submissions map[i64]json2.Any) {
	if kind !in ['entry', 'submission'] || !jsonl_identity(value) { return }
	id := field(value, 'id').i64()
	if kind == 'entry' {
		index.commits[id] = seq
		return
	}
	if previous := submissions[id] {
		if key := indexed_request(previous.as_map()) {
			if key in index.requests && index.requests[key] == id { index.requests.delete(key) }
		}
	}
	if key := indexed_request(value) { index.requests[key] = id }
}

// Build the ordered indexes once per recovered snapshot. No live file
// handles or credentials are retained, and callers only get owned copies.
pub struct JsonlReader {
	state         JsonlState
	conversations []i64
	tasks         []i64
	submissions   []i64
	entries       map[i64][]i64
	heads         map[i64][]i64
}

pub fn (r &JsonlRecovery) reader() JsonlReader {
	mut entries := map[i64][]i64{}
	mut heads := map[i64][]i64{}
	mut all := r.state.entries.keys()
	all.sort()
	for id in all {
		row := r.state.entries[id] or { continue }
		record := row.as_map()
		if !jsonl_integer(record, 'conversationId', -jsonl_safe_max) { continue }
		conversation := field(record, 'conversationId').i64()
		entries[conversation] << id
		if 'head' in record { heads[conversation] << id }
	}
	return JsonlReader{
		state: r.state.with_document_index()
		conversations: r.state.conversations.keys().sorted()
		tasks: r.state.tasks.keys().sorted()
		submissions: r.state.submissions.keys().sorted()
		entries: entries
		heads: heads
	}
}

// The first unconsumed index in the requested direction. Direction affects
// which side of the cursor is exclusive, not the inclusive bounds.
fn (scan JsonlScan) start(ids []i64, low i64, high i64) int {
	mut left := 0
	mut right := ids.len
	for left < right {
		i := left + (right - left) / 2
		advance := if scan.desc { ids[i] <= high && ids[i] < scan.after } else { ids[i] < low || ids[i] <= scan.after }
		if advance {
			left = i + 1
		} else {
			right = i
		}
	}
	return if scan.desc { left - 1 } else { left }
}

fn (scan JsonlScan) page(values []json2.Any) json2.Any {
	end := if values.len > scan.limit { scan.limit } else { values.len }
	mut out := {
		'items': json2.Any(values[..end].map(tail_snapshot(it)))
	}
	if end < values.len {
		last := values[end - 1].as_map()
		out['next'] = {
			'after': field(last, 'id')
			'order': json2.Any(if scan.desc { 'descending' } else { 'ascending' })
		}
	}
	return out
}

fn query_matches(record map[string]json2.Any, filters map[string]json2.Any, tasks bool) bool {
	for key, value in filters {
		match key {
			'order' {}
			'ownerTaskId', 'ownerConversationId' {
				owner := field(record, 'owner')
				if owner !is map[string]json2.Any { return false }
				name := if key == 'ownerTaskId' { 'taskId' } else { 'conversationId' }
				if !jsonl_integer(owner, name, -jsonl_safe_max) || field(owner, name).i64() != value.i64() {
					return false
				}
			}
			'conversationId' {
				if !jsonl_integer(record, key, -jsonl_safe_max) || field(record, key).i64() != value.i64() {
					return false
				}
			}
			'status' {
				if !tasks {
					if field(record, key) != value { return false }
				} else {
					state := field(record, 'state')
					if state !is map[string]json2.Any || field(state, key) != value { return false }
				}
			}
			else {
				if field(record, key) != value { return false }
			}
		}
	}
	return true
}

fn (scan JsonlScan) records(ids []i64, table map[i64]json2.Any, tasks bool) json2.Any {
	mut values := []json2.Any{cap: scan.limit + 1}
	step := if scan.desc { -1 } else { 1 }
	mut i := scan.start(ids, -jsonl_safe_max, jsonl_safe_max)
	for i >= 0 && i < ids.len && values.len <= scan.limit {
		id := ids[i]
		i += step
		row := table[id] or { continue }
		if query_matches(row.as_map(), scan.query, tasks) { values << row }
	}
	return scan.page(values)
}

struct JsonlSegment {
	id    i64
	upper i64
}

fn (reader &JsonlReader) lineage(id i64, high i64) ![]JsonlSegment {
	mut segments := []JsonlSegment{}
	mut seen := map[i64]bool{}
	mut current := id
	mut bound := high
	mut child_min := jsonl_last
	for {
		if current in seen { return error(jsonl_bad_fork) }
		seen[current] = true
		// A single after-ID must advance across every inherited segment.
		// Imported forks with interleaved IDs could silently lose a page.
		ids := reader.entries[current]
		if ids.len > 0 && ids[0] <= bound {
			if child_min != jsonl_last {
				last := JsonlScan{ desc: true, after: jsonl_last }.start(ids, jsonl_first, bound)
				if ids[last] >= child_min { return error(jsonl_bad_fork) }
			}
			child_min = ids[0]
		}
		row := reader.state.conversations[current] or { return error(jsonl_bad_fork) }
		segments << JsonlSegment{ id: current, upper: bound }
		conversation := row.as_map()
		if 'parent' !in conversation { break }
		parent := query_object(conversation, 'parent') or { return error(jsonl_bad_fork) }
		cut := query_id(parent, 'at') or { return error(jsonl_bad_fork) }
		current = query_id(parent, 'conversationId') or { return error(jsonl_bad_fork) }
		bound = contracts.jsonl_parent_bound(bound, cut)
	}
	return segments
}

// A fork inherits an inclusive prefix from each ancestor. Walk segments in
// ancestry order, not a global merge of all matching IDs.
fn (reader &JsonlReader) visible_entries(scan JsonlScan, id i64, low i64, high i64, heads bool) ![]json2.Any {
	mut chain := reader.lineage(id, high)!
	if !scan.desc { chain.reverse_in_place() }
	step := if scan.desc { -1 } else { 1 }
	mut values := []json2.Any{cap: scan.limit + 1}
	for segment in chain {
		if segment.upper < low { continue }
		ids := if heads { reader.heads[segment.id] } else { reader.entries[segment.id] }
		mut i := scan.start(ids, low, segment.upper)
		for i >= 0 && i < ids.len {
			key := ids[i]
			if !contracts.jsonl_in_page(key, scan.after, scan.desc, low, segment.upper) { break }
			entry := reader.state.entries[key] or { return error(jsonl_bad_fork) }
			values << entry
			if values.len > scan.limit { return values }
			i += step
		}
	}
	return values
}

fn (reader &JsonlReader) scan(op string, request map[string]json2.Any) !json2.Any {
	scan := scan_request(op, request)!
	query := scan.query
	match op {
		'scanConversations' { return scan.records(reader.conversations, reader.state.conversations, false) }
		'scanTasks' { return scan.records(reader.tasks, reader.state.tasks, true) }
		'scanSubmissions' { return scan.records(reader.submissions, reader.state.submissions, false) }
		'scanEntries' {
			id := query_id(query, 'conversationId')!
			low := query_optional_id(query, 'minEntryId', -jsonl_safe_max)!
			high := query_optional_id(query, 'maxEntryId', jsonl_safe_max)!
			return scan.page(reader.visible_entries(scan, id, low, high, false)!)
		}
		'scanDocuments' {
			return scan.page(reader.state.scan_documents(query, query_at(query)!, scan.after, scan.limit + 1)!)
		}
		else { return error(jsonl_query_error) }
	}
}

fn record_copy(table map[i64]json2.Any, id i64) json2.Any {
	row := table[id] or { return json2.null }
	return tail_snapshot(row)
}

// Missing records use JSON null. Unknown conversations for fork-scoped reads,
// invalid cursors and unavailable document history are distinct from misses.
pub fn (reader &JsonlReader) query(request map[string]json2.Any) !json2.Any {
	op := str_field(request, 'op')
	match op {
		'conversation', 'task', 'submission' {
			query_keys(request, ['op', 'id'])!
			id := query_id(request, 'id')!
			if op == 'conversation' { return record_copy(reader.state.conversations, id) }
			if op == 'task' { return record_copy(reader.state.tasks, id) }
			return record_copy(reader.state.submissions, id)
		}
		'submissionByRequest' {
			query_keys(request, ['op', 'conversationId', 'requestId'])!
			if field(request, 'requestId') !is string { return error(jsonl_query_error) }
			key := submission_key(query_id(request, 'conversationId')!, str_field(request, 'requestId'))
			id := reader.state.lookup.requests[key] or { return json2.null }
			return record_copy(reader.state.submissions, id)
		}
		'entry' {
			query_keys(request, ['op', 'conversationId', 'id'])!
			id := query_id(request, 'id')!
			if 'conversationId' in request {
				conversation := query_id(request, 'conversationId')!
				one := JsonlScan{ desc: true, after: jsonl_last }
				if reader.visible_entries(one, conversation, id, id, false)!.len == 0 { return json2.null }
			}
			seq := reader.state.lookup.commits[id] or { return json2.null }
			return {
				'entry': record_copy(reader.state.entries, id)
				'commitSeq': json2.Any(seq)
			}
		}
		'findLatestHeadMarker' {
			query_keys(request, ['op', 'conversationId', 'atOrBeforeEntryId'])!
			conversation := query_id(request, 'conversationId')!
			high := query_optional_id(request, 'atOrBeforeEntryId', jsonl_safe_max)!
			one := JsonlScan{ desc: true, after: jsonl_last }
			hits := reader.visible_entries(one, conversation, -jsonl_safe_max, high, true)!
			if hits.len == 0 { return json2.null }
			return tail_snapshot(hits[0])
		}
		'document' {
			query_keys(request, ['op', 'id', 'at'])!
			return reader.state.read_document(query_id(request, 'id')!, query_at(request)!)!
		}
		'findDocument' {
			query_keys(request, ['op', 'address', 'at'])!
			address := query_object(request, 'address')!
			query_keys(address, ['kind', 'key', 'scope'])!
			query_document_scope(address)!
			if field(address, 'kind') !is string || ('key' in address && field(address, 'key') !is string) {
				return error(jsonl_query_error)
			}
			return reader.state.find_document(address, query_at(request)!)!
		}
		else { return reader.scan(op, request)! }
	}
}
