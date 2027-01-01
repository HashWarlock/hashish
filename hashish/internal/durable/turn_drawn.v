module durable

// Session-side admission of a trusted widget input. Its typed data and
// its model parts enter the same append-only event as the submission.
// Reopening rechecks the projection, never invokes the widget again.
import encoding.utf8
import hashish.internal.model { board_selection, board_sender, digest, field, str_field, valid_uuid, valid_principal }
import json2

fn valid_drawn_key(key string) bool {
	return key.starts_with('drawn:') && valid_principal('sha256:' + key[6..])
}

fn drawn_name(value json2.Any, limit int) bool {
	if value !is string { return false }
	return value.len <= limit && !value.contains('\x00') && utf8.validate_str(value)
}

fn drawn_proposal(value json2.Any, request string) !map[string]json2.Any {
	if value !is map[string]json2.Any { return error(turn_invalid) }
	m := value.as_map()
	query_keys(m, ['type', 'entry', 'content', 'onAbort'])!
	if str_field(m, 'type') != 'input' || str_field(m, 'onAbort') != 'keep' {
		return error(turn_invalid)
	}
	entry := query_object(m, 'entry')!
	query_keys(entry, ['kind', 'data'])!
	kind := str_field(entry, 'kind')
	if kind == review_entry_kind {
		// Rebuild both the stored entry and its model parts. No user-supplied
		// text or extra fields can substitute for the derived projection.
		data := query_object(entry, 'data')!
		body := query_object(data, 'drawn')!
		author := query_object(data, 'author')!
		proposal := review_projection(request, str_field(author, 'person'), body)!
		store_same(value,proposal)!
		inbox_validate_submission(proposal)!
		return proposal
	}
	if kind != 'pi.canvas.send' || !valid_drawn_key(request) { return error(turn_invalid) }
	data := query_object(entry, 'data')!
	query_keys(data, ['author', 'harness', 'drawn'])!
	if str_field(data, 'harness') != 'drawn' { return error(turn_invalid) }
	person := query_object(data, 'author')!
	query_keys(person, ['kind', 'person', 'name'])!
	if str_field(person, 'kind') != 'person' || !valid_principal(str_field(person, 'person')) || !drawn_name(field(person, 'name'), 1024) {
		return error(turn_invalid)
	}
	drawn := query_object(data, 'drawn')!
	query_keys(drawn, ['board', 'name', 'selection', 'note'])!
	if !valid_uuid(str_field(drawn, 'board')) || !drawn_name(field(drawn, 'name'), 2048) {
		return error(turn_invalid)
	}
	note := field(drawn, 'note')
	if 'note' !in drawn || (note !is string && note !is json2.Null) { return error(turn_invalid) }
	if note is string {
		if !drawn_name(note, 16000) || note.len == 0 || note.runes().len > 4000 {
			return error(turn_invalid)
		}
	}
	selection := query_object(drawn, 'selection')!
	query_keys(selection, ['kind', 'region'])!
	if str_field(selection, 'kind') != 'region' { return error(turn_invalid) }
	rect := query_object(selection, 'region')!
	query_keys(rect, ['x', 'y', 'w', 'h'])!
	for k in ['x', 'y', 'w', 'h'] {
		n := field(rect, k)
		match n {
			int, i8, i16, i32, i64, u8, u16, u32, u64, f32, f64 {
				x := n.f64()
				if k in ['x', 'y'] {
					if !(x >= -1000000 && x <= 1000000) { return error(turn_invalid) }
				} else if !(x >= 0 && x <= 2000000) {
					return error(turn_invalid)
				}
			}
			else { return error(turn_invalid) }
		}
	}
	raw := field(m, 'content')
	if raw !is []json2.Any { return error(turn_invalid) }
	if raw.len != 2 { return error(turn_invalid) }
	expected := [board_sender(str_field(person, 'person'), str_field(person, 'name')),
		board_selection(str_field(drawn, 'board'), str_field(drawn, 'name'), rect, note)]
	for i, block in raw {
		if block !is map[string]json2.Any { return error(turn_invalid) }
		fields := block.as_map()
		if fields.len != 2 || str_field(fields, 'type') != 'text' || str_field(fields, 'text') != expected[i] {
			return error(turn_invalid)
		}
	}
	inbox_validate_submission(m)!
	return m
}

// The host calls this inside a locally scoped adapter. Freeze before the
// wait and ask the adapter to revalidate the same draft after acquiring
// the turn lock. It cannot change the model, head, edits or request scope.
pub fn (s TurnSession) submit_drawn(root string, product string, session string, request string, draft json2.Any, guard fn () bool) ! {
	if !s.review_target(root, product, session) || !valid_drawn_key(request) {
		return error(turn_invalid)
	}
	mut budget := JsonlBudget{ values: 128, bytes: 131072 }
	if !budget.accepts(draft, 0) { return error(turn_invalid) }
	frozen := tail_snapshot(draft)
	drawn_proposal(frozen,request)!
	s.admit_payload('input', request, digest(frozen), 'followUp', '', guard, frozen)!
}

// Only the matching, already placed entry can be read, through the same
// scope and live reference as the send. A pending entry has no transcript.
pub fn (s TurnSession) drawn_entry(root string, product string, session string, request string, draft json2.Any, guard fn () bool) !json2.Any {
	if !s.review_target(root, product, session) { return error(turn_invalid) }
	mut budget := JsonlBudget{ values: 128, bytes: 131072 }
	if !budget.accepts(draft, 0) { return error(turn_invalid) }
	key := digest(draft)
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closing || !r.bindings.allowed() || !guard() { return error(turn_invalid) }
	for item in r.state.requests {
		if item.key == request && item.drawn && item.content == key && item.entry > 0 {
			entry := r.store.owner.projection.memory.state.entries[item.entry] or { return error(turn_invalid) }
			return tail_snapshot(entry)
		}
	}
	return error(turn_invalid)
}
