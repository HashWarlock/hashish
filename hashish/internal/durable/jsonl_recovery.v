module durable

// Pi Durable format 1, packages/durable/src/storage/jsonl/storage.ts
// (MIT, docs/vroom/PI-LICENSE). Work on bounded, immutable input bytes.
// The caller decides whether to publish the resulting standalone copy.
import hashish.internal.contracts
import hashish.internal.model { field, jsonl_store_name, str_field }
import hashish.internal.schema { schema_integer }
import json2

const recovery_limit = 'Durable JSONL store exceeds recovery limits'
const recovery_invalid = 'Invalid Durable JSONL store'
const recovery_max_bytes = 16_777_216
const recovery_max_records = 65_536
const recovery_max_values = 1_048_576

pub struct JsonlRecovery {
	state JsonlState
pub:
	files  map[string]string
	report json2.Any
}

// Keys refer to an exact sidecar, sequence and ordinal. Positions remain
// 64 bit on all platforms, just like Pi's JSON safe integers.
struct RecoveryPoint {
	seq     i64
	ordinal i64
}

fn (p RecoveryPoint) key(filename string) string {
	return filename + ':' + p.seq.str() + ':' + p.ordinal.str()
}

fn (p RecoveryPoint) before(other RecoveryPoint) bool {
	return p.seq < other.seq || (p.seq == other.seq && p.ordinal < other.ordinal)
}

struct RecoveryBatch {
	seq    i64
	writes []json2.Any
}

struct RecoveryRecord {
	point   RecoveryPoint
	start   int
	payload map[string]json2.Any
}

struct RecoveryIndex {
mut:
	markers      []RecoveryBatch
	records      []RecoveryRecord
	positions    map[string]int
	by_file      map[string][]int
	confirmed    map[int]bool
	ends         map[string]int
	terminal     map[string]bool
	current_only map[string]bool
	retired      map[string]bool
	bases        map[string]RecoveryPoint
	total_bytes  int
	trailing     int
	leftovers    int
	values       int
	writes       int
	unconfirmed  int
	reclaimed    int
}

// Only call on numeric fields already checked by the wire codec.
fn recovery_num(data map[string]json2.Any, key string) i64 {
	value, _ := schema_integer(field(data, key))
	return value
}

fn recovery_file(write map[string]json2.Any) string {
	match str_field(write, 'type') {
		'task' {
			return 'task-' + recovery_num(field(write, 'value').as_map(), 'id').str() + '.jsonl'
		}
		'task.sidecar' { return 'task-' + recovery_num(write, 'id').str() + '.jsonl' }
		'document.create' {
			return 'doc-' + recovery_num(field(write, 'record').as_map(), 'id').str() + '.jsonl'
		}
		else { return 'doc-' + recovery_num(write, 'id').str() + '.jsonl' }
	}
}

// Retention depends on the last task state and the entire document
// history. A later terminal marker can make a missing record legitimate.
fn (mut r RecoveryIndex) marker(seq i64, writes []json2.Any) ! {
	r.writes += writes.len
	if r.writes > recovery_max_records { return error(recovery_limit) }
	for raw in writes {
		op := raw.as_map()
		match str_field(op, 'type') {
			'task' { r.terminal[recovery_file(op)] = true }
			'task.sidecar' { r.terminal[recovery_file(op)] = false }
			'document.retire' { r.retired[recovery_file(op)] = true }
			'document.create' {
				record := field(op, 'record').as_map()
				scope := field(record, 'scope')
				if scope !is map[string]json2.Any { return error(recovery_invalid) }
				if str_field(scope, 'kind') != 'conversation' || str_field(record, 'history') == 'latest' {
					r.current_only[recovery_file(op)] = true
				}
			}
			else {}
		}
	}
	r.markers << RecoveryBatch{ seq: seq, writes: writes }
}

fn (mut r RecoveryIndex) scan(filename string, bytes string) ! {
	if !jsonl_store_name(filename) { return error(recovery_invalid) }
	if bytes.len > recovery_max_bytes - r.total_bytes { return error(recovery_limit) }
	r.total_bytes += bytes.len
	if filename.ends_with('.reclaim') {
		// These are interrupted replacements. The original filename and the
		// published commit markers remain authoritative.
		r.leftovers++
		return
	}
	sidecar := filename != 'main.jsonl'
	kind := if sidecar { 'record' } else { 'commit' }
	mut previous := RecoveryPoint{}
	mut offset := 0
	mut indices := []int{}
	for offset < bytes.len {
		end := bytes.index_after('\n', offset) or { break }
		if r.markers.len + r.records.len >= recovery_max_records || end - offset > jsonl_max_line_bytes {
			return error(recovery_limit)
		}
		// Pi decodes each complete line with a fresh UTF-8 decoder. Consume
		// one optional signature here, keeping offsets in the original bytes.
		raw := bytes[offset..end].trim_string_left('\xef\xbb\xbf')
		line, used := jsonl_decode_counted(raw, kind) or { return error(recovery_invalid) }
		r.values += used
		if r.values > recovery_max_values { return error(recovery_limit) }
		point := RecoveryPoint{
			seq:     recovery_num(line, 'seq')
			ordinal: if sidecar { recovery_num(line, 'ordinal') } else { i64(0) }
		}
		if !contracts.jsonl_follows(previous.seq, previous.ordinal, point.seq, point.ordinal, sidecar) {
			return error('Durable JSONL records out of order')
		}
		if sidecar {
			indices << r.records.len
			r.positions[point.key(filename)] = r.records.len
			r.records << RecoveryRecord{
				start:   offset
				point:   point
				payload: field(line, 'payload').as_map()
			}
		} else {
			r.marker(point.seq, field(line, 'writes').as_array())!
		}
		previous = point
		offset = end + 1
	}
	r.trailing += bytes.len - offset
	r.ends[filename] = offset
	if sidecar { r.by_file[filename] = indices }
}

// A base can supersede earlier deltas only when the main log refers to
// that exact record. A later but uncommitted base never advances this cut.
fn (mut r RecoveryIndex) find_bases() {
	for batch in r.markers {
		for raw in batch.writes {
			op := raw.as_map()
			if str_field(op, 'type') !in ['document.create', 'document.change'] { continue }
			filename := recovery_file(op)
			if !r.current_only[filename] { continue }
			point := RecoveryPoint{ seq: batch.seq, ordinal: recovery_num(op, 'ordinal') }
			index := r.positions[point.key(filename)] or { continue }
			payload := r.records[index].payload
			if str_field(payload, 'type') == 'document' && recovery_file(payload) == filename
				&& str_field(field(payload, 'content').as_map(), 'kind') == 'base'
				&& (filename !in r.bases || r.bases[filename].before(point)) {
				r.bases[filename] = point
			}
		}
	}
}

fn (r &RecoveryIndex) optional(filename string, point RecoveryPoint) bool {
	older := filename in r.bases && point.before(r.bases[filename])
	return contracts.jsonl_reclaimed(filename.starts_with('task-'), r.terminal[filename],
		r.current_only[filename], r.retired[filename], older)
}

fn (mut r RecoveryIndex) resolve(op map[string]json2.Any, seq i64) !json2.Any {
	kind := str_field(op, 'type')
	if kind !in ['task.sidecar', 'document.create', 'document.change'] { return json2.Any(op) }
	filename := recovery_file(op)
	point := RecoveryPoint{ seq: seq, ordinal: recovery_num(op, 'ordinal') }
	index := r.positions[point.key(filename)] or { -1 }
	optional := r.optional(filename, point)
	mut payload := map[string]json2.Any{}
	if index >= 0 { payload = r.records[index].payload.clone() }
	matched := index >= 0 && recovery_file(payload) == filename
	if !contracts.jsonl_confirmation(index >= 0, matched, index in r.confirmed, optional) {
		return error('Missing, duplicate or mismatched Durable sidecar record')
	}
	if index >= 0 { r.confirmed[index] = true }
	if kind == 'document.create' {
		content := field(payload, 'content')
		if index >= 0 && str_field(content.as_map(), 'kind') != 'base' {
			return error('Durable document requires a base')
		}
		// A reclaimed creation still defines identity and scope. Rebuild
		// its metadata before applying the replacement base or retirement.
		base := if optional {
			json2.Any({
				'kind':    json2.Any('base')
				'version': json2.Any(1)
				'value':   json2.Any(map[string]json2.Any{})
			})
		} else {
			content
		}
		return json2.Any({
			'type':    json2.Any(kind)
			'record':  field(op, 'record')
			'content': base
		})
	}
	if optional { return json2.null }
	if kind == 'task.sidecar' {
		return json2.Any({
			'type':  json2.Any('task')
			'value': field(payload, 'value')
		})
	}
	return json2.Any({
		'type':    json2.Any(kind)
		'id':      field(op, 'id')
		'content': field(payload, 'content')
	})
}

// Obsolete payloads form a prefix. Uncommitted payloads form a suffix.
// Preserve retained records verbatim, including number and string spelling.
fn (mut r RecoveryIndex) retained(filename string, bytes string) !string {
	mut first := 0
	mut end := r.ends[filename]
	mut tail := false
	for index in r.by_file[filename] {
		record := r.records[index]
		action := contracts.jsonl_record_action(index in r.confirmed, tail, r.optional(filename, record.point))
		match action {
			0 { return error('Committed Durable record after an unconfirmed tail') }
			1 {
				if !tail { end = record.start }
				r.unconfirmed++
				tail = true
			}
			2 {
				r.reclaimed++
				first = -1
			}
			else {
				if first < 0 { first = record.start }
			}
		}
	}
	if first < 0 { return '' }
	return bytes[first..end]
}

pub fn recover_jsonl(files map[string]string) !JsonlRecovery {
	if 'main.jsonl' !in files { return error('Missing Durable main log') }
	if files.len > 256 { return error(recovery_limit) }
	mut r := RecoveryIndex{}
	mut names := files.keys()
	names.sort()
	for name in names { r.scan(name, files[name])! }
	r.find_bases()
	mut state := JsonlState{}
	for batch in r.markers {
		mut writes := []json2.Any{cap: batch.writes.len}
		for op in batch.writes {
			resolved := r.resolve(op.as_map(), batch.seq)!
			if resolved !is json2.Null { writes << resolved }
		}
		state.replay(writes, batch.seq) or { return error('Invalid committed Durable state') }
	}
	main := files['main.jsonl'][..r.ends['main.jsonl']]
	mut output := {
		'main.jsonl': main
	}
	mut size := main.len
	for name in names {
		if name !in r.by_file { continue }
		kept := r.retained(name, files[name])!
		if kept.len == 0 && (r.terminal[name] || (r.current_only[name] && r.retired[name]) || name in r.bases) {
			continue
		}
		output[name] = kept
		size += kept.len
	}
	last := if r.markers.len > 0 { r.markers.last().seq } else { i64(0) }
	return JsonlRecovery{
		state:  state
		files:  output
		report: {
			'format':             json2.Any('pi.durable.jsonl.v1')
			'needsRecovery':      json2.Any(size != r.total_bytes || files.len != output.len)
			'commits':            json2.Any(r.markers.len)
			'lastSequence':       json2.Any(last)
			'counts':             json2.Any(state.counts())
			'inputFiles':         json2.Any(files.len)
			'outputFiles':        json2.Any(output.len)
			'inputBytes':         json2.Any(r.total_bytes)
			'outputBytes':        json2.Any(size)
			'tornBytes':          json2.Any(r.trailing)
			'unconfirmedRecords': json2.Any(r.unconfirmed)
			'reclaimedRecords':   json2.Any(r.reclaimed)
			'leftoverReclaims':   json2.Any(r.leftovers)
		}
	}
}
