module durable

import hashish.internal.contracts
import hashish.internal.model { encode, render }
import json2

// Bound the entire read set, including every replay in an atomic batch.
// One change cannot reset another change's historical input budget.
struct PiDocBudget {
mut:
	bytes i64 = recovery_max_bytes
	edits JsonlEditBudget
}

struct PiDocRow {
	id        i64
	revision  i64
	version   int
	depth     int
	value     json2.Any
	bytes     int
	remaining i64
}

// Only ordinary Chord documents in the selected object type are eligible.
// Check the address, history policy and contract before loading user data.
fn (host &PiDocumentFile) load(head PiDocHead, name string, key string, mut budget PiDocBudget) !PiDocRow {
	def := host.defs[name] or { return error(pd_invalid) }
	pd_key(def, key)!
	rows := host.db.query_limited("SELECT id,revision,version,fingerprint,created_at,history,
		host IS NULL,meta IS NULL FROM chord_documents
		WHERE owner=? AND namespace='chord' AND kind=? AND key=? AND retired_at IS NULL",
		[host.owner, name, key], 1, 512)!
	if rows.len == 0 { return PiDocRow{} }
	r := rows[0]
	id := pi_number(r[0])!
	revision := pi_number(r[1])!
	version := pi_number(r[2])!
	created := pi_number(r[4])!
	if id < 2 || id >= head.next || created < 1 || created > head.seq
		|| revision < 1 || revision > head.seq - created + 1
		|| r[5] != 'none' || r[6] != '1' || r[7] != '1' {
		return error(pd_corrupt)
	}
	if version < 1 || version > 2147483647
		|| !contracts.document_compatible(int(version), def.version, r[3] == def.fingerprint, true) {
		return error(doc_changed)
	}
	limit := if budget.bytes < 4194304 { budget.bytes } else { i64(4194304) }
	parts := host.db.query_limited('SELECT seq,kind,version,content FROM chord_revisions
		WHERE document_id=? ORDER BY seq', [id.str()], 65, limit)!
	if parts.len == 0 || revision < parts.len { return error(pd_corrupt) }
	mut value := json2.Any(json2.null)
	prior := budget.edits.work
	mut previous := created - 1
	mut bytes := 0
	for i, part in parts {
		seq := pi_number(part[0])!
		if !contracts.persistence_part(i == 0, part[1] == 'base', part[2] == r[2], previous, seq, head.seq)
			|| (i == 0 && (seq == created) != (revision == parts.len)) {
			return error(pd_corrupt)
		}
		previous = seq
		for column in part { bytes += column.len }
		raw := doc_json(part[3])!
		if i == 0 {
			value = raw
		} else {
			if part[1] != 'delta' || raw !is []json2.Any { return error(pd_corrupt) }
			value = budget.edits.apply_edits(value, raw.as_array())!
		}
		if def.checked(value)!.len > 1048576 { return error(pd_corrupt) }
	}
	budget.bytes -= bytes
	remaining := jsonl_delta_work - (prior - budget.edits.work)
	return PiDocRow{id, revision, int(version), parts.len - 1, value, bytes, remaining}
}

// A change which would exceed a reader's aggregate work or byte limit
// must start a fresh base. Reserve space for the sequence, type and version.
fn (row PiDocRow) fits(ops []json2.Any, expected string, mut batch PiDocBudget) bool {
	text := encode(ops)
	if row.bytes + 48 + text.len > 4194304 { return false }
	doc_json(text) or { return false }
	start := if row.remaining < batch.edits.work { row.remaining } else { batch.edits.work }
	mut budget := JsonlEditBudget{ work: start }
	replayed := budget.apply_edits(row.value, ops) or { return false }
	batch.edits.work -= start - budget.work
	return render(replayed, .canonical) == expected
}
