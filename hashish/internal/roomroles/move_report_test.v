module roomroles

import hashish.internal.contracts
import json2

struct MoveCorpus {
	revision    string
	callbacks   int
	picker      []bool
	permissions []bool
	decisions   []int
	empty       []bool
	items       []bool
	members     []bool
	disclosure  [][]int
}

fn move_bit(mask int, bit int) bool {
	return (mask & (1 << bit)) != 0
}

fn test_pinned_move_report() ! {
	ref := json2.decode[MoveCorpus]($embed_file('testdata/pi-workspace-move.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.callbacks == 1 && ref.picker.len == 16 && ref.permissions.len == 8
	assert ref.decisions.len == 32 && ref.empty.len == 256 && ref.items.len == 32
	assert ref.members.len == 32 && ref.disclosure.len == 16
	for i, expect in ref.picker {
		assert contracts.move_candidate(move_bit(i, 0), move_bit(i, 1), move_bit(i, 2), move_bit(i, 3)) == expect
	}
	for i, expect in ref.permissions {
		assert contracts.move_authorized(move_bit(i, 0), move_bit(i, 1), move_bit(i, 2)) == expect
	}
	for i, expect in ref.decisions {
		assert contracts.move_outcome(true, move_bit(i, 0), move_bit(i, 1), move_bit(i, 2), move_bit(i, 3), move_bit(i, 4)) == expect
	}
	for i, expect in ref.empty {
		// Bit 7 records archived places. By itself it does not change the result.
		assert contracts.move_empty(int(move_bit(i, 0)), int(move_bit(i, 1)), int(move_bit(i, 2)),
			int(move_bit(i, 3)), int(move_bit(i, 4)), int(move_bit(i, 5)), int(move_bit(i, 6))) == expect
	}
	for i, expect in ref.items {
		assert contracts.move_loses_item(move_bit(i, 0), move_bit(i, 1), move_bit(i, 2), move_bit(i, 3), move_bit(i, 4)) == expect
	}
	party := 'person/visitor'
	for i, expect in ref.members {
		mut grants := []Grant{}
		if move_bit(i, 0) {
			grants << Grant{ at: 'from', party: party, role: if move_bit(i, 1) {
				'admin'
			} else {
				'editor'
			} }
		}
		if move_bit(i, 3) { grants << Grant{ at: 'to', party: party, role: 'editor' } }
		if move_bit(i, 4) { grants << Grant{ at: 'child', party: party, role: 'editor' } }
		child := Step{'child', move_bit(i, 2)}
		old := decide(party, [], [child, Step{'from', false}, Step{'pi', false}], grants)!
		next := decide(party, [], [child, Step{'to', false}, Step{'pi', false}], grants)!
		assert contracts.move_loses_party(move_bit(i, 0), old.role != 'none', next.role != 'none') == expect
	}
	for i, result in ref.disclosure {
		assert result == [
			contracts.move_disclosure(true, move_bit(i, 0) && move_bit(i, 1)),
			contracts.move_disclosure(true, move_bit(i, 2) && move_bit(i, 3)),
		]
	}
	println('PASS 392 Pi move cases covering destinations, rights, structural decisions, empty reports, inherited items, parties and disclosure')
}
