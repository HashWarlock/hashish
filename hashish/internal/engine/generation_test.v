module engine

import json2

fn test_follow_up_requires_the_actual_answer_at_the_current_cut() {
	mut answer := {
		'role':     json2.Any('assistant')
		'message':  'Review the owner'
		'revision': 9
	}
	mut packet := {
		'revision': json2.Any(9)
		'entries':  []json2.Any{}
	}
	assert !includes_answer(packet, 9)
	packet['entries'] = [json2.Any(answer.clone())]
	assert includes_answer(packet, 9)
	assert !includes_answer(packet, 8)
	for key in ['message', 'revision', 'role', 'sourceId'] {
		mut changed := answer.clone()
		changed[key] = if key == 'message' { '' } else { 'other' }
		packet['entries'] = [json2.Any(changed)]
		assert !includes_answer(packet, 9)
	}
	answer['revision'] = 8
	packet['entries'] = [json2.Any(answer)]
	assert !includes_answer(packet, 9)
}
