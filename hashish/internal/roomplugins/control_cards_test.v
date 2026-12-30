module roomplugins

import hashish.internal.model
import json2

fn check_control_card(observation json2.Any) ! {
	args := model.encode(source_value(observation, 'args'))
	text := control_card(source_text(observation, 'tool'), source_text(observation, 'status'), args, 3, 'later')!
	reply := source_body(text)!
	assert model.render(reply, .canonical) == model.render(source_value(observation, 'expected'), .canonical), text
}

fn test_control_tool_card_callbacks_and_matrix() ! {
	fixture := model.parse_json($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-control-cards.json').to_string())!
	assert source_text(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := source_list(fixture, 'cases')
	assert cases.len == 2
	mut n := 0
	for group in cases {
		for observation in source_list(group, 'items') {
			check_control_card(observation)!
			n++
		}
	}
	assert n == 14
	matrix := source_list(fixture, 'matrix')
	assert matrix.len == 65
	for observation in matrix { check_control_card(observation)! }
}

fn test_control_card_never_echoes_sensitive_or_partial_sources() ! {
	for target in ['dir:private/team', 'git:https://name:login@example.invalid/a/b',
		'npm:@team/package?key=value'] {
		args := model.encode({
			'kind':  json2.Any('object')
			'value': json2.Any({
				'source': json2.Any(target)
			})
		})
		label := source_body(control_card(control_prefix + 'install', 'done', args, 1, 'first')!)!
		assert 'object' !in label.as_map()
		assert !model.encode(label).contains(target)
	}
	if _ := control_card('other', 'error', '{}', 1, 'first') {
		assert false
	}
	if _ := control_card(control_prefix + 'apply', 'finished', '{}', 1, 'first') {
		assert false
	}
	if _ := control_card(control_prefix + 'switch', 'done', '{"kind":"object","kind":"cut"}', 1, 'first') {
		assert false
	}
}
