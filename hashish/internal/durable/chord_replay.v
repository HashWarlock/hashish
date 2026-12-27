module durable

import hashish.internal.contracts
import hashish.internal.model { encode, field, render, str_field }
import json2

fn store_packet(seq i64, next i64, writes []json2.Any) json2.Any {
	return {'seq': json2.Any(seq), 'nextId': next, 'writes': writes}
}

fn (s &StoreProjection) declaration() !json2.Any {
	return store_packet(1, 2, store_layout(s.owner)!)
}

// Invert only primary operations. Claims, projections, indexes and
// revision numbers are verified by regenerating the entire packet.
fn store_primary(owner string, writes []json2.Any) ![]json2.Any {
	mut batch := []json2.Any{}
	for raw in writes {
		if raw !is map[string]json2.Any { return error(store_invalid) }
		op := raw.as_map()
		kind := str_field(op, 'kind')
		match kind {
			'put' {
				name := str_field(op, 'table')
				if !name.starts_with(owner + ':') { return error(store_invalid) }
				table := name.all_after(':')
				if table in ['record_ids', 'entry_heads'] { continue }
				if table !in ['entries', 'tasks', 'conversations', 'submissions'] { return error(store_invalid) }
				record := query_object(query_object(op, 'row')!, 'record')!
				typ := if table == 'entries' { 'entry' } else { table[..table.len - 1] }
				batch << json2.Any({'type': json2.Any(typ), 'value': record})
			}
			'document.create' {
				record := query_object(op, 'record')!
				meta := str_field(record, 'meta')
				mut create, _, _ := parse_memory_frame(meta)!
				check_commit_numbers(meta, 0)!
				create.delete('createdAt')
				mut content := query_object(op, 'base')!.clone()
				content.delete('fingerprint')
				content['kind'] = 'base'
				batch << json2.Any({'type': json2.Any(kind), 'record': create, 'content': content})
				if 'retiredAt' in record {
					batch << json2.Any({'type': json2.Any('document.retire'), 'id': field(record, 'id')})
				}
			}
			'document.change' {
				mut content := query_object(op, 'content')!.clone()
				content.delete('fingerprint')
				batch << json2.Any({'type': json2.Any(kind), 'id': field(op, 'id'), 'content': content})
			}
			'document.retire' {
				batch << json2.Any({'type': json2.Any(kind), 'id': field(op, 'id')})
			}
			else { return error(store_invalid) }
		}
	}
	return batch
}

fn store_same(actual json2.Any, expected json2.Any) ! {
	if render(actual, .canonical) != render(expected, .canonical) { return error(store_invalid) }
}

fn (mut s StoreProjection) declare(raw json2.Any) ! {
	declaration := s.declaration()!
	store_same(raw, declaration)!
	if !contracts.store_successor(s.memory.state.seq, 1, s.next, 2, true) { return error(store_invalid) }
	s.commits << declaration
	s.memory.state.seq = 1
	s.bytes = encode(declaration).len
}

// A refusal leaves this batch entirely unapplied. The caller controls
// whether earlier accepted batches may be published.
fn (mut s StoreProjection) stage(batch []json2.Any, next i64, incoming ?json2.Any, mut copies JsonlCopyBudget) ! {
	head := s.memory.state.seq
	seq := head + 1
	d := s.memory.prepare(batch, seq, mut copies)!
	mut floor := s.next
	for id, _ in d.part.claimed { floor = contracts.store_raise(floor, id) }
	if !contracts.store_successor(head, seq, floor, next, false) { return error(store_invalid) }
	writes := s.writes(d)!
	packet := store_packet(seq, next, writes)
	if raw := incoming { store_same(raw, packet)! }
	size := encode(packet).len
	if size > recovery_max_bytes - s.bytes { return error(store_invalid) }
	s.memory.install(d)!
	for item in writes {
		op := item.as_map()
		match str_field(op, 'kind') {
			'document.create' { s.revisions[field(field(op, 'record').as_map(), 'id').i64()] = 1 }
			'document.change' { s.revisions[field(op, 'id').i64()]++ }
			else {}
		}
	}
	s.next = next
	s.commits << packet
	s.bytes += size
}

fn (mut s StoreProjection) replay(commits []json2.Any) ! {
	mut copies := JsonlCopyBudget{}
	for raw in commits {
		if raw !is map[string]json2.Any { return error(store_invalid) }
		if s.memory.state.seq == 0 {
			s.declare(raw)!
			continue
		}
		seq := query_id(raw, 'seq')!
		next := query_id(raw, 'nextId')!
		writes := field(raw, 'writes')
		if writes !is []json2.Any || !contracts.store_successor(s.memory.state.seq, seq, s.next, next, false) {
			return error(store_invalid)
		}
		batch := store_primary(s.owner, writes.as_array())!
		s.stage(batch, next, raw, mut copies)!
	}
}
