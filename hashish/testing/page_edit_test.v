module testing

import json2
import time

struct EditDocument {
	revision string
	digest   string
	traces   []DomEdit
}

struct DomEdit {
	name    string
	text    string
	before  DomSnapshot
	after   DomSnapshot
	events  []TextInputEvent
	refused bool
}

struct DomSnapshot {
	parts []EditPart
	owner string
	start EditPoint
	end   EditPoint
}

fn input_trace() ![]DomEdit {
	data := json2.decode[EditDocument]($embed_file('@VMODROOT/hashish/testing/testdata/pi-insert-text.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.digest.len == 64 && data.traces.len == 17
	return data.traces
}

fn replay_edit(step DomEdit) ! {
	// The pinned callback prevents the single letter b. Configure the
	// editor from the scenario, independently of the expected result.
	prevent := step.name.starts_with('puts nothing')
	mut editor := page_editor({
		'field': EditField{
			parts:   step.before.parts
			prevent: fn [prevent] (event TextInputEvent) bool {
				assert event.kind == 'beforeinput' && event.cancelable
				return prevent
			}
		}
		'other': EditField{ parts: [EditPart{ text: 'aaaa' }] }
	})!
	match step.before.owner {
		'field' { editor.select_range(EditSelection{'field', step.before.start, step.before.end})! }
		'other' { editor.caret('other', EditPoint{0, 2})! }
		'none' {}
		else { return error('Invalid fixture') }
	}
	if applied := editor.insert_text('field', step.text) {
		assert !step.refused
		assert applied == !prevent
	} else {
		assert step.refused
		assert err.msg().contains('no caret in the element')
	}
	assert editor.parts('field')! == step.after.parts, step.name
	assert editor.parts('other')! == [EditPart{ text: 'aaaa' }]
	assert editor.events('field')! == step.events, step.name
	assert editor.events('other')!.len == 0
	if sel := editor.selection() {
		assert sel.field == step.after.owner
		if sel.field == 'field' {
			assert sel.start == step.after.start && sel.end == step.after.end
		} else {
			assert sel.start == EditPoint{0, 2} && sel.end == sel.start
		}
	} else {
		assert step.after.owner == 'none'
	}
	editor.close()!
}

fn test_chromium_editor_selections_and_commits() ! {
	traces := input_trace()!
	mut n := 0
	for step in traces {
		replay_edit(step)!
		n += step.events.len
	}
	assert n == 29
	mut samples := []i64{}
	for i in 0 .. 31 {
		start := time.new_stopwatch()
		for step in traces { replay_edit(step)! }
		elapsed := start.elapsed().nanoseconds()
		if i != 0 { samples << elapsed }
	}
	println('Matched 17 Chromium edits, including all 4 pinned callbacks, 29 input events and the mentions helper.')
	println(json2.encode({
		'editor_17_ns': samples
	}))
}

fn refuse_range(mut editor PageEditor, start EditPoint, end EditPoint) ! {
	editor.select_range(EditSelection{'field', start, end}) or {
		assert err.msg() == unavailable
		return
	}
	assert false
}

fn test_surrogates_chips_cancelled_input_and_focus_changes() ! {
	mut input := [EditPart{ text: 'a😀b' }, EditPart{ element: true, text: '@Leo' }]
	mut editor := page_editor({
		'field': EditField{ parts: input }
		'other': EditField{}
	})!
	input[0] = EditPart{ text: 'changed' }
	editor.caret('field', EditPoint{0, 1})!
	for point in [EditPoint{0, 2}, EditPoint{0, 5}, EditPoint{1, 1}, EditPoint{-1, 3}, EditPoint{-2, 0},
		EditPoint{max_int, max_int}, EditPoint{0, -1}] {
		refuse_range(mut editor, point, point)!
	}
	refuse_range(mut editor, EditPoint{0, 3}, EditPoint{0, 1})!
	refuse_range(mut editor, EditPoint{-1, 2}, EditPoint{-1, 1})!
	refuse_range(mut editor, EditPoint{-1, 1}, EditPoint{0, 0})!
	for invalid in ['\x00', 'x'.repeat(4097), [u8(255)].bytestr()] {
		if _ := editor.insert_text('field', invalid) {
			assert false
		}
	}
	assert editor.events('field')!.len == 0
	assert editor.parts('field')![0].text == 'a😀b'
	assert editor.insert_text('field', '東京')!
	assert editor.parts('field')![0].text == 'a東京😀b'
	mut snapshot := editor.parts('field')!
	snapshot.clear()
	assert editor.parts('field')!.len == 2
	sel := editor.selection() or { return error('lost selection') }
	assert sel.end == EditPoint{0, 3}
	editor.caret('other', EditPoint{-1, 0})!
	if _ := editor.insert_text('field', 'private') {
		assert false
	}
	assert editor.insert_text('other', 'ask @Leo')!
	assert editor.insert_text('other', ' ')!
	assert editor.parts('other')! == [EditPart{ text: 'ask @Leo ' }]
	assert editor.events('other')!.map(it.data) == ['ask @Leo', 'ask @Leo', ' ', ' ']
	editor.clear_selection()!
	if _ := editor.insert_text('other', 'private') {
		assert false
	}
	editor.close()!
	if _ := editor.events('other') {
		assert false
	}
	if _ := editor.insert_text('field', 'after close') {
		assert false
	}
}

fn test_replacement_budget_and_child_count_refuse_without_dispatch() ! {
	mut editor := page_editor({
		'field': EditField{ parts: [EditPart{ text: 'a'.repeat(65536) }] }
		'chips': EditField{ parts: []EditPart{len: 256, init: EditPart{ element: true, text: 'x' }} }
	})!
	editor.caret('field', EditPoint{0, 65536})!
	if _ := editor.insert_text('field', 'x') {
		assert false
	}
	assert editor.events('field')!.len == 0
	editor.select_range(EditSelection{'field', EditPoint{0, 65535}, EditPoint{0, 65536}})!
	assert editor.insert_text('field', 'b')!
	assert editor.parts('field')![0].text.ends_with('ab')
	editor.caret('chips', EditPoint{-1, 256})!
	if _ := editor.insert_text('chips', 'x') {
		assert false
	}
	assert editor.events('chips')!.len == 0
	editor.select_range(EditSelection{'chips', EditPoint{-1, 0}, EditPoint{-1, 256}})!
	assert editor.insert_text('chips', 'new')!
	assert editor.parts('chips')! == [EditPart{ text: 'new' }]
	editor.close()!
}
