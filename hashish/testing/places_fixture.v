module testing

import hashish.internal.contracts
import hashish.internal.roomroles
import hashish.internal.model { encode, field, str_field }
import json2
import sync

// A caller-owned test directory for one synthetic agent session. Grants
// are set by the fixture, never passed in the tool's arguments.
pub struct TestPlace {
pub:
	workspace  string
	parent     string
	name       string
	is_private bool
}

@[heap]
struct PlaceBook {
	gate &sync.Mutex = sync.new_mutex()
mut:
	roles    map[string]string
	receipts map[string]TestPlace
	created  []TestPlace
}

@[noinit]
pub struct TestPlaces {
	book &PlaceBook
}

pub fn test_places(root string) !TestPlaces {
	if !thing_text(root) { return error(unavailable) }
	return TestPlaces{&PlaceBook{
		roles: {
			root: 'none'
		}
	}}
}

pub fn (p TestPlaces) set_role(workspace string, role string) ! {
	mut b := p.book
	b.gate.lock()
	defer { b.gate.unlock() }
	if workspace !in b.roles || role !in ['none', 'viewer', 'participant', 'editor', 'admin'] {
		return error(unavailable)
	}
	b.roles[workspace] = role
}

// Inspection is for the test author. The tool response contains only
// the new ID, even when the caller is allowed to create a private child.
pub fn (p TestPlaces) created() []TestPlace {
	b := p.book
	b.gate.lock()
	defer { b.gate.unlock() }
	return b.created.clone()
}

fn place_input(raw json2.Any) !TestPlace {
	if raw !is map[string]json2.Any { return error(unavailable) }
	row := raw.as_map()
	parent := str_field(row, 'workspace')
	name := str_field(row, 'name')
	priv := field(row, 'private')
	if row.len != 2 + int('private' in row) || !thing_text(parent) || name.len !in 1 .. 801
		|| name.runes().len > 200 || ('private' in row && priv !is bool) {
		return error(unavailable)
	}
	return TestPlace{ parent: parent, name: name, is_private: priv == json2.Any(true) }
}

fn place_accept(raw json2.Any) bool {
	place_input(raw) or { return false }
	return true
}

fn (p TestPlaces) make(receipt string, raw json2.Any) !json2.Any {
	if !thing_text(receipt) { return error(unavailable) }
	input := place_input(raw)!
	mut b := p.book
	b.gate.lock()
	defer { b.gate.unlock() }
	parent := input.parent
	rank := roomroles.ranks.index(b.roles[parent])
	editor := rank >= 3 && contracts.creation_private(true, input.is_private, rank)
	old := b.receipts[receipt] or { TestPlace{} }
	same := old.parent == parent && old.name == input.name && old.is_private == input.is_private
	action := contracts.fixture_make_place(parent in b.roles, editor, input.name.runes().len,
		receipt in b.receipts, same, b.created.len)
	mut id := old.workspace
	if action == 0 { return error(unavailable) }
	if action == 2 {
		id = 'test-place-' + (b.created.len + 1).str()
		if id in b.roles { id += '-child' }
		row := TestPlace{ ...input, workspace: id }
		b.created << row
		b.receipts[receipt] = row
		b.roles[id] = 'none'
	}
	return {
		'text': json2.Any(encode({
			'workspace': json2.Any(id)
		}))
	}
}

pub fn (p TestPlaces) plugin() Plugin {
	return Plugin{
		name:  'pi.test-places'
		tools: [
			Tool{
				name:        'make'
				replay_safe: true
				sequential:  true
				accept:      place_accept
				execute:     fn [p] (receipt string, args json2.Any) !json2.Any {
					return p.make(receipt, args)!
				}
			},
		]
	}
}
