module engine

import hashish.internal.broker { Broker, Skill }
import hashish.internal.extensions { Manifest, PromptCache }
import hashish.internal.model { digest, encode, field, parse_json, str_field, string_list }
import json2

fn model_policy_host(data map[string]json2.Any) Harness {
	mut skills := map[string]Skill{}
	for item in field(data, 'rows').as_array() {
		row := item.as_map()
		name := str_field(row, 'provider')
		mut levels := map[string][]string{}
		mut ids := []string{}
		for value in field(row, 'models').as_array() {
			entry := value.as_map()
			id := str_field(entry, 'model')
			ids << id
			levels[id] = string_list(entry, 'thinkingLevels')
		}
		if ids.len == 0 { continue }
		worker := Manifest{
			name:            'ext.model-' + name
			kind:            'tool'
			model_ids:       ids
			thinking_levels: levels
			input:           {
				'requestId':     json2.Any('string')
				'context':       'object'
				'prompt':        'string'
				'modelId':       'string'
				'thinkingLevel': 'string'
			}
			output:          {
				'text':         json2.Any('string')
				'model':        'string'
				'inputTokens':  'integer'
				'outputTokens': 'integer'
			}
			prompt_cache:    PromptCache{ enabled: true, warm: true, short_seconds: {
				ids[0]: i64(120)
			} }
		}
		skills[name] = Skill{ steps: [worker.name], worker: worker }
	}
	return Harness{
		registry: {
			'sessionDefaults': field(data, 'defaults')
		}
		broker:   Broker{
			agents: {
				'reader':  []string{}
				'owner':   skills.keys()
				'limited': ['alpha']
			}
			skills: skills
			master: 'owner'
		}
	}
}

fn test_approved_model_policy_matches_pi() ! {
	cases := parse_json($embed_file('@VMODROOT/hashish/internal/engine/testdata/pi-model-policy.json').to_string())!.as_array()
	assert cases.len == 135
	for i, value in cases {
		data := value.as_map()
		h := model_policy_host(data)
		mut result := map[string]json2.Any{}
		h.review_models('owner', true, true, TurnChoice{}, mut result)
		assert digest(field(result, 'suggestedModel')) == digest(field(data, 'expected')), '${i}: ${encode(result)}'
		assert ('providerUnavailable' in result) == field(data, 'unavailable').bool(), i.str()
		assert 'defaultProvider' !in result
		if 'suggestedModel' in result {
			assert h.approved_model('owner', turn_choice(field(result, 'suggestedModel').as_map()))
		}
	}
}

fn test_policy_visibility_and_explicit_approval_survive_fallbacks() ! {
	cases := parse_json($embed_file('@VMODROOT/hashish/internal/engine/testdata/pi-model-policy.json').to_string())!.as_array()
	h := model_policy_host(cases[0].as_map())
	mut room := map[string]json2.Any{}
	h.review_models('limited', true, true, TurnChoice{}, mut room)
	assert str_field(field(room, 'suggestedModel').as_map(), 'provider') == 'alpha'
	assert field(room, 'promptCaches').as_map().keys() == ['alpha']
	assert !encode(room).contains('review')
	for flags in [[false, true], [true, false]] {
		mut hidden := {
			'defaultProvider': json2.Any('review')
			'defaultModelId':  'a/b:1'
		}
		h.review_models('owner', flags[0], flags[1], TurnChoice{ provider: 'review' }, mut hidden)
		assert hidden.len == 0
	}
	saved := TurnChoice{ provider: 'review', model_id: 'a/b:1', thinking: 'medium', run_thinking: 'high' }
	for actor in ['owner', 'limited', 'reader'] {
		mut choice := {
			'defaultProvider': json2.Any(saved.provider)
			'defaultModelId':  saved.model_id
		}
		h.review_models(actor, true, true, saved, mut choice)
		assert 'suggestedModel' !in choice
		assert ('providerUnavailable' in choice) == (actor != 'owner')
		if actor != 'owner' {
			assert !encode(choice).contains('review')
		}
	}
	mut setting := cases[0].as_map().clone()
	setting['defaults'] = parse_json('{"model":{"provider":"review","model":"a/b:1","thinking":"medium"}}')!
	mut denied := map[string]json2.Any{}
	model_policy_host(setting).review_models('limited', true, true, TurnChoice{}, mut denied)
	assert 'providerUnavailable' in denied
	assert 'suggestedModel' !in denied
	assert !encode(denied).contains('review')
}

fn test_model_search_keeps_account_keys_and_current_grants() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/engine/testdata/pi-model-policy.json').to_string())!.as_array()
	h := model_policy_host(data[0].as_map())
	assert h.provider_hits('reader', '', 'fast')!.len == 0
	assert h.provider_hits('limited', 'review', 'review')!.len == 0
	assert h.provider_hits('limited', 'review', 'lrg')! == parse_json('[{"provider":"alpha","modelId":"large"}]')!.as_array()
	both := h.provider_hits('owner', 'alpha', 'lrg')!
	assert both.len == 2 && str_field(both[0].as_map(), 'provider') == 'alpha'
	assert str_field(h.provider_hits('owner', 'review', 'lrg')![0].as_map(), 'provider') == 'review'
	assert h.provider_hits('owner', '', 'rvw/a/b:1')! == parse_json('[{"provider":"review","modelId":"a/b:1"}]')!.as_array()
}

fn test_single_model_alias_is_not_validated_or_returned_as_a_model_id() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/engine/testdata/pi-model-policy.json').to_string())!.as_array()
	base := model_policy_host(data[0].as_map())
	alias := 'special_' + 'x'.repeat(132)
	worker := Manifest{
		name: 'ext.model-single'
		kind: 'tool'
		input: {
			'requestId': json2.Any('string')
			'context': 'object'
			'prompt': 'string'
		}
		output: base.broker.skills['review'].worker.output
	}
	mut skills := base.broker.skills.clone()
	skills[alias] = Skill{ steps: [worker.name], worker: worker }
	h := Harness{...base, broker: Broker{...base.broker, skills: skills}}
	result := h.provider_hits('owner', '', 'special')!
	assert result.len == 1 && result[0].as_map().keys() == ['provider']
	assert str_field(result[0].as_map(), 'provider') == alias
	assert h.provider_hits('limited', '', 'special')!.len == 0
	assert h.provider_hits('owner', '', 'lrg')!.len == 2
}
