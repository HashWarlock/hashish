module durable

// Pi packages/durable/src/storage/memory.ts. See docs/vroom/PI-LICENSE.
// A document's address can be reused after retirement. Metadata remains
// available at earlier points even when content is current-only.
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

struct JsonlScope {
	kind  string
	owner i64
}

fn jsonl_scope(scope json2.Any) !JsonlScope {
	if scope !is map[string]json2.Any { return error(jsonl_bad_state) }
	kind := str_field(scope, 'kind')
	if kind == 'session' { return JsonlScope{ kind: kind } }
	name := kind + 'Id'
	if kind !in ['conversation', 'task'] || !jsonl_integer(scope, name, -jsonl_safe_max) {
		return error(jsonl_bad_state)
	}
	return JsonlScope{ kind: kind, owner: field(scope, name).i64() }
}

fn (scope JsonlScope) key() string {
	return scope.kind + ':' + scope.owner.str()
}

struct JsonlLifetime {
	created      i64
	scope        string
	current_only bool
mut:
	retired i64
	record  map[string]json2.Any
}

// Only rewindable documents need revisions. Each delta retains its edits,
// with the count since the last base also serving as an offset to that base.
struct JsonlRevision {
	seq     i64
	version i64
	base    json2.Any = json2.null
	ops     []json2.Any
	deltas  int
}

fn (doc &JsonlDocument) detached() json2.Any {
	return {
		'record':          tail_snapshot(doc.record)
		'version':         json2.Any(doc.version)
		'value':           tail_snapshot(doc.value)
		'deltasSinceBase': json2.Any(doc.deltas)
	}
}

fn (s &JsonlState) read_document(id i64, at i64) !json2.Any {
	mut budget := JsonlEditBudget{}
	return s.read_document_with_budget(id, at, mut budget)!
}

fn (s &JsonlState) read_document_with_budget(id i64, at i64, mut budget JsonlEditBudget) !json2.Any {
	life := s.lifetimes[id] or { return json2.null }
	// Pi reports unavailable history even before creation or after retirement.
	if at != -1 && life.current_only { return error('Document does not retain historical content') }
	if !contracts.jsonl_document_alive(life.created, life.retired, at) { return json2.null }
	if at == -1 {
		doc := s.documents[id] or { return error(jsonl_bad_state) }
		return doc.detached()
	}
	revisions := s.revisions[id] or { return error(jsonl_bad_state) }
	mut low := 0
	mut high := revisions.len
	for low < high {
		mid := low + (high - low) / 2
		if revisions[mid].seq <= at {
			low = mid + 1
		} else {
			high = mid
		}
	}
	if low == 0 { return error(jsonl_bad_state) }
	last := revisions[low - 1]
	first := low - 1 - last.deltas
	if first < 0 || revisions[first].base !is map[string]json2.Any { return error(jsonl_bad_state) }
	mut value := json2.Any(revisions[first].base)
	for i in first + 1 .. low {
		value = budget.apply_edits(value, revisions[i].ops)!
	}
	return JsonlDocument{ record: life.record, version: last.version, value: value, deltas: last.deltas }.detached()
}

fn (s &JsonlState) find_document(address map[string]json2.Any, at i64) !json2.Any {
	key, _ := jsonl_address(address)!
	if at == -1 {
		id := s.current[key] or { return json2.null }
		life := s.lifetimes[id] or { return error(jsonl_bad_state) }
		return tail_snapshot(life.record)
	}
	// Nonempty lifetimes for an address are disjoint and appended in commit
	// order, even if a replacement has a smaller ID than its predecessor.
	ids := s.by_address[key] or { return json2.null }
	mut low := 0
	mut high := ids.len
	for low < high {
		mid := low + (high - low) / 2
		if s.lifetimes[ids[mid]].created <= at {
			low = mid + 1
		} else {
			high = mid
		}
	}
	if low == 0 { return json2.null }
	life := s.lifetimes[ids[low - 1]] or { return error(jsonl_bad_state) }
	if !contracts.jsonl_document_alive(life.created, life.retired, at) { return json2.null }
	return tail_snapshot(life.record)
}

// Build one sorted ID per document for the immutable reader. Sorting once
// avoids quadratic insertion work on a store with descending document IDs.
fn (s &JsonlState) with_document_index() JsonlState {
	mut groups := map[string][]i64{}
	mut ids := s.lifetimes.keys()
	ids.sort()
	for id in ids {
		groups[s.lifetimes[id].scope] << id
	}
	return JsonlState{ ...s, by_scope: groups }
}

// Rows are borrowed until JsonlScan.page copies them for the caller.
fn (s &JsonlState) scan_documents(query map[string]json2.Any, at i64, after i64, limit int) ![]json2.Any {
	scope := jsonl_scope(field(query, 'scope'))!
	if limit < 1 || ('kind' in query && field(query, 'kind') !is string) {
		return error(jsonl_bad_state)
	}
	kind := str_field(query, 'kind')
	if s.by_scope.len == 0 && s.lifetimes.len > 0 {
		return s.with_document_index().scan_documents(query, at, after, limit)
	}
	ids := s.by_scope[scope.key()] or { return []json2.Any{} }
	start := JsonlScan{ after: after }.start(ids, -jsonl_safe_max, jsonl_safe_max)
	mut rows := []json2.Any{cap: int_min(limit, ids.len - start)}
	for id in ids[start..] {
		life := s.lifetimes[id] or { return error(jsonl_bad_state) }
		if !contracts.jsonl_document_alive(life.created, life.retired, at) { continue }
		if 'kind' in query && str_field(life.record, 'kind') != kind { continue }
		rows << json2.Any(life.record)
		if rows.len == limit { break }
	}
	return rows
}
