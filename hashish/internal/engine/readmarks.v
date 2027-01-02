module engine

import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.readmarks
import hashish.internal.schema { schema_integer }
import json2

// Overlay a single viewer's private data after direct interactive access.
// A broken preference store must not block the room or falsely report
// unread messages. No private fields are added to CLI, MCP or agent calls.
fn (h Harness) viewer_rooms(host Host, rooms []json2.Any) []json2.Any {
	if rooms.len == 0 { return rooms }
	product := h.broker.product_id
	marks := readmarks.read(h.root, product, host.user) or {
		// Distinguish lost access to personal marks from a first visit.
		// Never serialize the store's error, local path or viewer scope.
		mut unavailable := []json2.Any{cap: rooms.len}
		for value in rooms {
			mut room := value.as_map().clone()
			room['readStatusUnavailable'] = true
			unavailable << json2.Any(room)
		}
		return unavailable
	}
	mut result := []json2.Any{cap: rooms.len}
	for value in rooms {
		mut room := value.as_map().clone()
		facts := durable.session_facts(h.root, product, room) or {
			result << value
			continue
		}
		seen := marks[str_field(room, 'id')]
		room['answerRevision'] = field(facts, 'answerRevision')
		room['readRevision'] = seen
		room['sessionStatus'] = durable.status_of(facts, seen)
		if 'failureCode' in facts { room['failureCode'] = field(facts, 'failureCode') }
		result << json2.Any(room)
	}
	return result
}

fn (h Harness) mark_seen(host Host, op Operation, skills map[string]string) !json2.Any {
	if 'vroom.read' !in skills || host.user == '' || str_field(op.request, 'tool') != 'vroom.seen' {
		return error('Vroom access denied')
	}
	product := h.broker.product_id
	args := field(op.request, 'args').as_map()
	id := str_field(args, 'id')
	answer, outside := schema_integer(field(args, 'answerRevision'))
	if args.len != 2 || id == '' || outside != 0 || answer < 1 || answer > 2147483647 {
		return error('Expected room ID and answer revision')
	}
	facts := durable.seen_answer(h.root, product, id, int(answer))!
	h.recheck_room_read(host)!
	seen := readmarks.advance(h.root, product, host.user, id, int(answer))!
	return {
		'product':        json2.Any(product)
		'id':             id
		'answerRevision': field(facts, 'answerRevision')
		'readRevision':   seen
		'sessionStatus':  durable.status_of(facts, seen)
	}
}
