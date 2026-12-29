module hashish

import hashish.internal.model
import json2

fn test_preference_choices_against_pinned_component_and_its_tests() ! {
	pin := model.parse_json($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preference-choice.json').to_string())!.as_map()
	assert pin['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut count := 0
	mut upstream := 0
	for entry in pin['traces']!.as_array() {
		trace := entry.as_map()
		if 'title' in trace { upstream++ }
		row := new_vroom_preference_choice(trace['options']!.as_array(), trace['initial']!)!
		mut issued := map[int]VroomPreferencePick{}
		for step in trace['steps']!.as_array() {
			item := step.as_map()
			id := item['id']!.int()
			text := item['text']!.str()
			if item['op']!.str() == 'pick' {
				if request := row.pick(text) {
					assert id == issued.len + 1
					assert request.value.str() == text
					issued[id] = VroomPreferencePick(request)
				} else {
					assert id == 0
				}
			} else {
				assert item['op']!.str() == 'settle'
				request := issued[id] or { return error('Unknown choice') }
				assert row.settle(request, item['message']!.str())
				assert !row.settle(request, 'late')
			}
			view := row.view()
			assert view.pending == item['pending']!.int()
			assert view.refusal == item['refusal']!.str()
			assert view.value == trace['initial']!
			count++
		}
	}
	assert upstream == 4 && count == 25
	println('Matched four Pi preference choice cases and two additional menus across 25 steps.')
}

fn test_choices_reject_ambiguous_labels_and_foreign_results() ! {
	for options in [[json2.Any(1), json2.Any('1')], [json2.Any('x'), json2.Any('x')],
		[json2.Any(json2.null)], [json2.Any('a\x00b')]] {
		if _ := new_vroom_preference_choice(options, json2.null) {
			assert false
		}
	}
	options := [json2.Any('dark'), json2.Any('light')]
	a := new_vroom_preference_choice(options, 'dark')!
	b := new_vroom_preference_choice(options, 'dark')!
	one := a.pick('light')?
	two := b.pick('light')?
	assert !a.settle(two, 'private')
	assert a.view().pending == 1
	a.observe(false, json2.null)!
	assert !a.view().connected && a.view().value.str() == 'dark'
	if _ := a.pick('dark') {
		assert false
	}
	assert a.settle(one, 'refused')
	a.observe(true, 'light')!
	assert a.view().value.str() == 'light' && a.view().connected
	assert b.settle(two, '')
	assert b.view().value.str() == 'dark'
}
