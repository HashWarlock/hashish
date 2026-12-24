module engine

import hashish.internal.extensions { Manifest }
import hashish.internal.model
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

fn test_broker_checks_the_reviewed_level_against_every_nonempty_offer() {
	legacy := Manifest{ model_ids: ['model-a'] }
	assert offered_choice(legacy, TurnChoice{model_id: 'model-a'})
	assert !offered_choice(legacy, TurnChoice{model_id: 'model-a', thinking: 'off'})
	assert !offered_choice(legacy, TurnChoice{model_id: 'model-a', run_thinking: 'off'})
	for mask in 1 .. 128 {
		mut offers := []string{}
		for i, name in model.thinking_levels {
			if mask & (int(1) << i) != 0 { offers << name }
		}
		assert thinking_mask(offers) == mask
		worker := Manifest{
			model_ids: ['model-a']
			thinking_levels: {'model-a': offers}
		}
		for i, name in model.thinking_levels {
			mut expected := offers.last()
			for level in offers {
				if model.thinking_levels.index(level) >= i {
					expected = level
					break
				}
			}
			for run in ['', 'off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'other'] {
				choice := TurnChoice{model_id: 'model-a', thinking: name, run_thinking: run}
				assert offered_choice(worker, choice) == (run == expected)
			}
		}
		for bad in ['', 'none', 'OFF', 'high '] {
			assert !offered_choice(worker, TurnChoice{model_id: 'model-a', thinking: bad, run_thinking: offers[0]})
		}
	}
}
