module hashish

import json2
import time

fn test_live_panel_api_and_typed_route() ! {
	user := 'sha256:' + 'b'.repeat(64)
	room := '00000000-0000-0000-0000-000000000001'
	registry := open_vroom_registry(user, 'billing', room, .session_parts, fn (q VroomRegistryCheck) VroomRegistryGrant {
		if q.items.len > 0 && q.items[0].control.placement != 'beside' {
			return VroomRegistryGrant{}
		}
		return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	defer { registry.close() or {} }
	entry := VroomRegistryItem{
		key: 'notes.pane'
		reference: 'notes'
		control: VroomControl{ slot: 'side' }
	}
	registry.register(VroomRegistryOwner{ plugin: 'notes' }, [entry])!
	view := registry.read()!
	assert view.parts.menu == ['notes.pane']
	assert view.entries[0].item.control.tabs == 'one'
	value := registry.control(VroomRegistryEntry(view.entries[0]), fn (row VroomRegistryEntry) !json2.Any {
		return json2.Any(row.item.reference)
	})!
	assert value.str() == 'notes'

	shape := VroomSideShape[string]{
		parse: fn (piece []string) ?VroomSideValue[string] {
			if piece.len == 0 { return VroomSideValue[string]{ value: 'start', inner: ['summary'] } }
			if piece[0] != 'notes' { return none }
			return VroomSideValue[string]{ value: piece[0], inner: piece[1..].clone() }
		}
		format: fn (name string) []string { return [name] }
	}
	read := shape.read(['notes', 'more'])!
	assert read.value == 'notes' && read.inner == ['more'] && !read.replace
	assert shape.piece_of('notes', []) == ['notes']
	assert shape.piece_of('notes', ['a/b']) == ['notes', 'a/b']
	assert shape.read([])!.value == 'start'
	bad := shape.read(['invalid'])!
	assert bad.replace && bad.replacement == ['start', 'summary']
	assert !vroom_bare_side_replace([])
	assert vroom_bare_side_replace(['stray'])
}
