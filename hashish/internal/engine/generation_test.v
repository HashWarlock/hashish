module engine

import hashish.internal.broker { Broker }
import hashish.internal.durable
import os
import rand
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

fn test_reset_follow_up_needs_only_the_approved_new_range() {
	handoff := { 'readyReset': json2.Any('handoff') }
	empty := { 'readyReset': json2.Any('empty') }
	mut view := {
		'revision': json2.Any(11)
		'omittedEntries': 0
		'entries': []json2.Any{}
	}
	assert includes_boundary(view, empty, 11)
	assert !includes_boundary(view, empty, 10)
	assert !includes_boundary(view, handoff, 11)
	view['omittedEntries'] = 1
	assert !includes_boundary(view, empty, 11)
	view['omittedEntries'] = 0
	user := {
		'role': json2.Any('user')
		'message': 'Handoff'
		'revision': 11
	}
	view['entries'] = [json2.Any(user)]
	assert includes_boundary(view, handoff, 11)
	assert !includes_boundary(view, empty, 11)
	view['entries'] = [json2.Any(user), json2.Any(user)]
	assert !includes_boundary(view, handoff, 11)
	for key in ['role','message','revision','sourceId'] {
		mut changed := user.clone()
		changed[key] = if key == 'role' { 'assistant' } else { '' }
		view['entries'] = [json2.Any(changed)]
		assert !includes_boundary(view, handoff, 11)
	}
	view.delete('entries')
	assert !includes_boundary(view, empty, 11)
}

fn deny_budget_guard() ! {
	return error('Revoked budget grant')
}

// Use the same registry boundary as a reviewed model, and the production
// policy lookup at each saved revision. Read every revision again once
// the original has been cleared and all historical forks have diverged.
fn test_room_budgets_match_pi_agent_forks_and_reopens() ! {
	oracle := model.parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-budget-profiles.json').to_string())!.as_map()
	assert model.str_field(oracle, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	steps := model.field(oracle, 'steps').as_array()
	assert steps.len == 44
	root := os.join_path(os.temp_dir(), 'room-budget-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	h := Harness{root: root, broker: Broker{product_id: 'shop'}}
	actor := 'owner@' + model.sha('owner')
	source := $embed_file('@VMODROOT/examples/vroom/model-choices.json').to_string()
	mut policy := model.parse_json(source.replace('sha256:REPLACE_WITH_REVIEWED_BINARY_DIGEST',
		model.sha('approved choice')))!.as_map().clone()
	mut tools := model.field(policy, 'extensions').as_map().clone()
	mut manifest := model.field(tools, 'ext.model-choice').as_map().clone()
	manifest['contextWindow'] = 160
	manifest['compaction'] = model.field(oracle, 'compaction')
	tools['ext.model-choice'] = manifest
	policy['extensions'] = tools
	worker := extensions.registry(policy, ['ext.model-choice'], ['extension-v1'])!['ext.model-choice']
	assert budget_offers(worker).len == 10
	provider := model.str_field(oracle, 'provider')
	mut ids := map[string]string{}
	for pass in 0 .. 2 {
		for i, row in steps {
			step := row.as_map()
			room := model.str_field(step, 'room')
			revision := model.field(step, 'revision').int()
			mut args := model.field(step, 'input').as_map().clone()
			action := model.str_field(args, 'action')
			if pass == 0 && action in ['create', 'fork'] {
				ids[room] = rand.uuid_v4()
				if action == 'fork' { args['sourceId'] = ids[model.str_field(args, 'sourceId')] }
			}
			id := ids[room]
			if pass == 0 && action != 'read' {
				args['id'] = id
				args['requestId'] = rand.uuid_v4()
				args['revision'] = revision - 1
				if action == 'set_compaction' {
					if _ := durable.apply(root, 'shop', actor, args) { assert false }
					if _ := durable.set_compaction(root, 'shop', actor, args, deny_budget_guard) { assert false }
					saved := durable.set_compaction(root, 'shop', actor, args, fn () ! {})!
					assert durable.set_compaction(root, 'shop', actor, args, fn () ! {})! == saved
					if _ := durable.set_compaction(root, 'shop', actor, args, deny_budget_guard) { assert false }
				} else {
					durable.apply(root, 'shop', actor, args)!
				}
			}
			for expected in model.field(step, 'expected').as_array() {
				values := expected.as_map()
				choice := TurnChoice{provider: provider, model_id: model.str_field(values, 'modelId')}
				resolved, profile := h.room_budget(worker, choice, id, revision)!
				assert resolved.enabled == model.field(values, 'enabled').bool(), 'step ' + i.str()
				assert resolved.reserve_tokens == model.field(values, 'reserveTokens').int()
				assert resolved.keep_recent_tokens == model.field(values, 'keepRecentTokens').int()
				assert resolved.background_tokens == model.field(values, 'backgroundTokens').int()
				other, other_name := h.room_budget(worker, TurnChoice{...choice, provider: 'other'}, id, revision)!
				assert other_name == '' && other.reserve_tokens == worker.budget('', choice.model_id)!.reserve
				if profile != '' {
					if _, _ := h.room_budget(Manifest{}, choice, id, revision) { assert false }
				}
			}
		}
	}
	for _, id in ids {
		result := durable.read(root, 'shop', id)!.as_map()
		for entry in model.field(result, 'entries').as_array() {
			assert 'profile' !in entry.as_map() && 'provider' !in entry.as_map()
		}
	}
}
