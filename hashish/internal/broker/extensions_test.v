module broker

import hashish.internal.catalog { load_catalog }
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os

// Use a valid manifest without installing a worker. Registry inspection,
// discovery and schema failures must never require process execution.
const candidate = '{
  "productId":"dispatch", "master":"master", "agents":{"master":[],"worker":["score","feed"],"other":[]},
  "extensions":{
    "ext.score":{"protocol":1,"kind":"tool","digest":"DIGEST","input":{"priority":"integer"},"output":{"urgent":"boolean"}},
    "ext.feed":{"protocol":1,"kind":"connector","digest":"DIGEST","input":{},"output":{"records":"array"}},
    "ext.stats":{"protocol":1,"kind":"exporter","digest":"DIGEST","input":{},"output":{"text":"string"}}
  },
  "tools":["ext.score","ext.feed","ext.stats","catalog.review","catalog.publish"],
  "skills":{
    "score":{"description":"Score","steps":["ext.score"]},
    "feed":{"description":"Review","steps":["ext.feed","catalog.review"]},
    "stats":{"description":"Summary","steps":["ext.stats"]}
  },
  "toolchains":["v-native","extension-v1"],"mcps":[],"productManagement":["catalog.publish"],"directives":[]
}'

fn extension_policy(source string) !map[string]json2.Any {
	return parse_json(source.replace('DIGEST', sha('fixture')))!.as_map()
}

fn test_review_requires_opt_in_closed_manifests_and_restricted_composition() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	b := new_broker(c, extension_policy(candidate)!)!
	for mutation in [
		[',"extension-v1"', ''],
		['"tools":["ext.score",', '"tools":['],
		['"tools":[', '"tools":["ext.absent",'],
		['ext.score', 'context.query'],
		['ext.score', 'ext.../command'],
		['ext.score', 'ext.a.b'],
		['"protocol":1', '"protocol":2'],
		['"protocol":1', '"protocol":"1"'],
		['"kind":"tool"', '"kind":"script"'],
		['"kind":"tool"', '"kind":"tool","command":"app"'],
		['DIGEST', 'sha256:1234'],
		['DIGEST', 'sha256:' + 'A'.repeat(64)],
		['"urgent":"boolean"', '"urgent":"number"'],
		['"urgent":"boolean"', ''],
		['"priority":"integer"', '"a.b":"integer"'],
		['"records":"array"', '"property":"array"'],
		['"input":{}', '"input":{"user":"string"}'],
		['"steps":["ext.feed","catalog.review"]', '"steps":["ext.feed"]'],
		['"steps":["ext.feed","catalog.review"]', '"steps":["ext.feed","catalog.publish"]'],
		['"steps":["ext.score"]', '"steps":["ext.score","catalog.review"]'],
		['"steps":["ext.score"]', '"steps":["ext.score"],"backend":"mongodb"'],
		['"steps":["ext.stats"]', '"steps":["catalog.review","ext.stats"],"backend":"mongodb"'],
	] {
		bad := candidate.replace(mutation[0], mutation[1])
		assert bad != candidate
		if _ := new_broker(c, extension_policy(bad)!) {
			assert false, 'Unexpectedly accepted ' + mutation[1]
		}
	}
	changed := extension_policy(candidate.replace('DIGEST', sha('new worker')))!
	assert new_broker(c, changed)!.pin != b.pin
	assert !contracts.extension_scope(false, true, 'ext.x', true)
	assert !contracts.extension_scope(true, false, 'ext.x', true)
	assert !contracts.extension_scope(true, true, 'ext.x', false)
	assert !contracts.extension_scope(true, true, '', true)
}

fn test_discovery_inputs_and_directives_use_the_same_grant() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	b := new_broker(c, extension_policy(candidate)!)!
	assert field(b.contract('other').as_map(), 'tools').as_array().len == 0
	tools := field(b.contract('worker').as_map(), 'tools').as_array()
	assert tools.map(str_field(it.as_map(), 'name')) == ['feed', 'score']
	assert !encode(tools).contains('sha256:')
	worker := b.authorize('worker', 'score')!
	worker.validate_args({
		'priority': json2.Any(5)
	})!
	for bad in ['{}', '{"priority":false}', '{"priority":1.5}', '{"priority":9007199254740992}',
		'{"priority":2,"name":"ext.stats"}'] {
		if _ := worker.validate_args(parse_json(bad)!.as_map()) {
			assert false, bad
		}
	}
	for name in ['stats', 'feed'] {
		skill := b.authorize('master', name)!
		skill.validate_args(map[string]json2.Any{})!
		if _ := skill.validate_args({
			'user': json2.Any('anonymous')
		}) {
			assert false
		}
	}
	for target in ['ext.feed', 'catalog.review', 'ext.score'] {
		mut policy := extension_policy(candidate)!
		policy['directives'] = parse_json('[{"id":"stop","standard":"IT","statement":"Blocked",
			"requires":[],"deny":["' + target + '"],"denyIfMissing":[]}]')!
		blocked := new_broker(c, policy)!
		name := if target == 'ext.score' { 'score' } else { 'feed' }
		for actor in ['master', 'worker'] {
			assert !encode(blocked.contract(actor)).contains('"name":"' + name + '"')
			if _ := blocked.authorize(actor, name) {
				assert false
			} else {
				assert err.msg().contains(target + ' denied by')
			}
		}
	}
}

const retry_settings = '{"enabled":true,"maxRetries":3,"baseDelayMs":2000,"maxAgentDelayMs":60000}'
const model_candidate = '{
  "productId":"dispatch","master":"master","agents":{"master":[],"worker":["ask"],"other":[]},
  "extensions":{"ext.model-local":{"protocol":1,"kind":"tool","digest":"DIGEST","retry":RETRY,
    "input":{"requestId":"string","prompt":"string","context":"object"},
    "output":{"text":"string","model":"string","inputTokens":"integer","outputTokens":"integer"}}},
  "tools":["ext.model-local"],"skills":{"ask":{"description":"Ask","steps":["ext.model-local"]}},
  "toolchains":["v-native","extension-v1"],"mcps":[],"productManagement":[],"directives":[]
}'

fn test_retry_policy_is_reviewed_with_the_model_and_never_an_argument() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	source := model_candidate.replace('RETRY', retry_settings)
	b := new_broker(c, extension_policy(source)!)!
	ask := b.authorize('worker', 'ask')!
	assert ask.worker.model_interface()
	assert ask.worker.retry == parse_json(retry_settings)!.as_map()
	assert !encode(b.contract('worker')).contains('maxRetries')
	if _ := b.authorize('other', 'ask') { assert false }
	mut input := parse_json('{"requestId":"id","prompt":"Hello","context":{}}')!.as_map()
	ask.validate_args(input)!
	for key in ['retry', 'retryPolicy', 'maxRetries'] {
		input[key] = parse_json(retry_settings)!
		if _ := ask.validate_args(input) { assert false, key }
		input.delete(key)
	}
	// An unchanged executable still requires fresh approval for a policy change.
	for settings in [retry_settings.replace('true', 'false'), retry_settings.replace(':3', ':0'),
		retry_settings.replace(':3', ':8'), retry_settings.replace(':2000', ':1'),
		retry_settings.replace(':60000', ':600000'), retry_settings.replace(':60000', ':1')] {
		reviewed := new_broker(c, extension_policy(model_candidate.replace('RETRY', settings))!)!
		assert reviewed.pin != b.pin
		worker := reviewed.authorize('worker', 'ask')!.worker
		assert worker.digest == ask.worker.digest
		assert worker.retry == parse_json(settings)!.as_map()
	}
	legacy := new_broker(c, extension_policy(model_candidate.replace(',"retry":RETRY', ''))!)!
	assert legacy.pin != b.pin
	assert legacy.authorize('worker', 'ask')!.worker.retry.len == 0
}

fn test_model_window_and_completion_signature_require_independent_approval() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	plain := model_candidate.replace('RETRY', retry_settings)
	extended := plain.replace('"output":{', '"output":{"stopReason":"string",')
	original := new_broker(c, extension_policy(plain)!)!
	mut pins := []string{}
	for source in [plain, extended] {
		for window in [0, 4096, 8192] {
			config := if window == 0 {
				source
			} else {
				source.replace('"protocol":1,', '"protocol":1,"contextWindow":' + window.str() + ',')
			}
			reviewed := new_broker(c, extension_policy(config)!)!
			assert reviewed.pin !in pins
			pins << reviewed.pin
			ask := reviewed.authorize('worker', 'ask')!
			assert ask.worker.digest == sha('fixture')
			assert ask.worker.context_window == window
			if source == extended {
				for limit in [1, 256, 8192] {
					bounded := config.replace('"protocol":1,', '"protocol":1,"maxOutputTokens":' + limit.str() + ',')
					variant := new_broker(c, extension_policy(bounded)!)!
					assert variant.pin !in pins
					pins << variant.pin
					assert variant.authorize('worker', 'ask')!.worker.max_output_tokens == limit
					assert variant.contract('worker') == original.contract('worker')
				}
			}
			assert ('stopReason' in ask.worker.output) == (source == extended)
			// Reviewed settings and result fields never become caller inputs.
			assert reviewed.contract('worker') == original.contract('worker')
			mut input := parse_json('{"requestId":"id","prompt":"Hello","context":{}}')!.as_map()
			ask.validate_args(input)!
			for key, value in {'contextWindow': json2.Any(4096), 'stopReason': json2.Any('length'),
				'maxOutputTokens': json2.Any(256), 'recoverableLength': json2.Any(true)} {
				input[key] = value
				if _ := ask.validate_args(input) { assert false, key }
				input.delete(key)
			}
		}
	}
	assert pins[0] == original.pin
}

fn test_model_poll_budget_is_reviewed_and_never_a_caller_option() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	source := model_candidate.replace('RETRY', retry_settings)
	legacy := new_broker(c, extension_policy(source)!)!
	assert legacy.authorize('worker', 'ask')!.worker.max_polls == 0
	mut pins := [legacy.pin]
	for limit in [1, 256] {
		config := source.replace('"protocol":1,', '"protocol":1,"maxPolls":' + limit.str() + ',')
		reviewed := new_broker(c, extension_policy(config)!)!
		assert reviewed.pin !in pins
		pins << reviewed.pin
		ask := reviewed.authorize('worker', 'ask')!
		assert ask.worker.digest == sha('fixture') && ask.worker.max_polls == limit
		assert reviewed.contract('worker') == legacy.contract('worker')
		mut input := parse_json('{"requestId":"id","prompt":"Hello","context":{}}')!.as_map()
		ask.validate_args(input)!
		for key in ['maxPolls', 'poll', 'deferred', 'pollAfterMs'] {
			input[key] = json2.Any(1)
			if _ := ask.validate_args(input) { assert false, key }
			input.delete(key)
		}
	}
	for limit in ['null', '[]', '{}', 'true', '"1"', '0', '-1', '257', '4294967297', '1.25'] {
		config := source.replace('"protocol":1,', '"protocol":1,"maxPolls":' + limit + ',')
		if _ := new_broker(c, extension_policy(config)!) { assert false, limit }
	}
	config := source.replace('"protocol":1,', '"protocol":1,"maxPolls":1,')
	// A reviewed policy can permit polls while explicitly disabling retries.
	disabled := new_broker(c, extension_policy(config.replace('true', 'false'))!)!
	assert disabled.authorize('worker', 'ask')!.worker.max_polls == 1
	for bad in [config.replace(',"retry":' + retry_settings, ''), config.replace(retry_settings, '{}'),
		config.replace('ext.model-local', 'ext.local'), config.replace('"context":"object"', '"context":"string"')] {
		assert bad != config
		if _ := new_broker(c, extension_policy(bad)!) { assert false }
	}
}

fn test_deferred_cancellation_requires_separate_review_and_is_never_an_argument() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	source := model_candidate.replace('RETRY', retry_settings)
	polling := source.replace('"protocol":1,', '"protocol":1,"maxPolls":2,')
	legacy := new_broker(c, extension_policy(polling)!)!
	assert !legacy.authorize('worker', 'ask')!.worker.cancel_deferred
	mut pins := [legacy.pin]
	for enabled in [true, false] {
		flag := '"cancelDeferred":' + enabled.str() + ','
		config := polling.replace('"protocol":1,', '"protocol":1,' + flag)
		reviewed := new_broker(c, extension_policy(config)!)!
		assert reviewed.pin !in pins
		pins << reviewed.pin
		ask := reviewed.authorize('worker', 'ask')!
		assert ask.worker.cancel_deferred == enabled && ask.worker.max_polls == 2
		assert ask.worker.digest == sha('fixture')
		assert reviewed.contract('worker') == legacy.contract('worker')
		mut input := parse_json('{"requestId":"id","prompt":"Hello","context":{}}')!.as_map()
		ask.validate_args(input)!
		for key in ['cancelDeferred', 'cancel', 'cancelled'] {
			input[key] = json2.Any(true)
			if _ := ask.validate_args(input) { assert false, key }
			input.delete(key)
		}
		for invalid in [config.replace('"maxPolls":2,', ''), config.replace('"maxPolls":2,', '"maxPolls":0,'),
			config.replace(',"retry":' + retry_settings, ''), config.replace('ext.model-local', 'ext.local'),
			candidate.replace('"protocol":1,', '"protocol":1,' + flag)] {
			if _ := new_broker(c, extension_policy(invalid)!) { assert false, invalid }
		}
	}
	for bad in ['null', '0', '1', '"true"', '"false"', '[]', '{}'] {
		config := polling.replace('"protocol":1,', '"protocol":1,"cancelDeferred":' + bad + ',')
		if _ := new_broker(c, extension_policy(config)!) { assert false, bad }
	}
}

fn test_retry_registry_requires_approved_model_signature_and_closed_policy() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	source := model_candidate.replace('RETRY', retry_settings)
	for mutation in [['"tools":["ext.model-local"]', '"tools":[]'], [',"extension-v1"', ''],
		['ext.model-local', 'ext.local'], ['"context":"object"', '"context":"string"'],
		['"outputTokens":"integer"', '"count":"integer"'], ['"text":"string",', ''],
		['"prompt":"string"', '"prompt":"string","option":"string"']] {
		bad := source.replace(mutation[0], mutation[1])
		assert bad != source
		if _ := new_broker(c, extension_policy(bad)!) { assert false, mutation[0] }
	}
	for kind in ['tool', 'connector', 'exporter'] {
		field := '"kind":"' + kind + '"'
		bad := candidate.replace(field, field + ',"retry":' + retry_settings)
		assert bad != candidate
		if _ := new_broker(c, extension_policy(bad)!) { assert false, kind }
	}
	for bad in ['null', '[]', 'true', '{}', '{"enabled":false}',
		retry_settings.replace('true', '"true"'), retry_settings.replace('true', '1'),
		retry_settings.replace('"enabled":true,', ''), retry_settings.replace('"maxRetries":3,', ''),
		retry_settings.replace('"baseDelayMs":2000,', ''), retry_settings.replace(',"maxAgentDelayMs":60000', ''),
		retry_settings.replace(':3', ':-1'), retry_settings.replace(':3', ':9'),
		retry_settings.replace(':3', ':1.5'), retry_settings.replace(':3', ':"3"'),
		retry_settings.replace(':3', ':4294967297'), retry_settings.replace(':2000', ':0'),
		retry_settings.replace(':2000', ':600001'), retry_settings.replace(':60000', ':0'),
		retry_settings.replace(':60000', ':600001'), retry_settings.replace('}', ',"extra":0}')] {
		assert bad != retry_settings
		if _ := new_broker(c, extension_policy(model_candidate.replace('RETRY', bad))!) {
			assert false, 'Unexpected retry policy ' + bad
		}
	}
}

fn test_model_selection_is_bound_to_the_approved_registry_and_tool_contract() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	source := model_candidate.replace('RETRY', retry_settings)
	registry := source.replace('"input":{', '"modelIds":["team/fast","team/review:v2"],"input":{"modelId":"string",')
	b := new_broker(c, extension_policy(registry)!)!
	ask := b.authorize('worker', 'ask')!
	assert ask.worker.model_ids == ['team/fast', 'team/review:v2']
	assert encode(b.contract('worker')).contains('team/review:v2')
	assert !encode(b.contract('other')).contains('team/review:v2')
	legacy := new_broker(c, extension_policy(source)!)!
	changed := new_broker(c, extension_policy(registry.replace('review:v2', 'review:v3'))!)!
	assert b.pin != legacy.pin && b.pin != changed.pin
	secret_label := registry.replace('team/review:v2', 'password:fixture')
	if _ := new_broker(c, extension_policy(secret_label)!) {
		assert false, 'Credential marker entered the approved model list'
	} else {
		assert err.msg() == 'Model identifier contains a potential credential'
	}
	mut input := parse_json('{"requestId":"id","prompt":"Hello","context":{}}')!.as_map()
	if _ := ask.validate_args(input) { assert false, 'Missing model ID' }
	for id in ask.worker.model_ids {
		input['modelId'] = id
		ask.validate_args(input)!
		if _ := legacy.authorize('worker', 'ask')!.validate_args(input) { assert false }
	}
	for id in ['', 'team/review', 'Team/fast', 'team/review:v3', 'team/review:v2 '] {
		input['modelId'] = id
		if _ := ask.validate_args(input) { assert false, 'Unapproved model ID: ' + id }
	}
}

fn test_thinking_choices_are_reviewed_per_model_and_only_effective_values_reach_workers() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	source := model_candidate.replace('RETRY', retry_settings).replace('"input":{',
		'"modelIds":["small","large"],"thinkingLevels":{"small":["off"],"large":["off","high"]},"input":{"modelId":"string","thinkingLevel":"string",')
	b := new_broker(c, extension_policy(source)!)!
	changed := new_broker(c, extension_policy(source.replace('["off","high"]', '["off","low"]'))!)!
	assert b.pin != changed.pin
	ask := b.authorize('worker', 'ask')!
	spec := ask.input_schema()
	properties := field(spec, 'properties').as_map()
	assert field(properties, 'thinkingLevel').as_map()['enum']! == parse_json('["off","high"]')!
	assert 'runThinkingLevel' !in properties && 'thinkingLevels' !in properties
	assert !encode(b.contract('other')).contains('thinkingLevel')
	base := '{"requestId":"id","prompt":"Hello","context":{},"modelId":"large","thinkingLevel":"high"}'
	ask.validate_args(parse_json(base)!.as_map())!
	ask.validate_args(parse_json(base.replace('large', 'small').replace('high', 'off'))!.as_map())!
	for invalid in [base.replace('large', 'small'), base.replace('high', 'medium'),
		base.replace(',"thinkingLevel":"high"', ''), base.replace('thinkingLevel', 'runThinkingLevel'),
		base.replace('"high"', '"high","runThinkingLevel":"off"')] {
		if _ := ask.validate_args(parse_json(invalid)!.as_map()) { assert false, invalid }
	}
	for tool in ['vroom.generate', 'vroom.write'] {
		room := Skill{steps: [tool]}
		mut args := parse_json('{"id":"room","revision":1,"requestId":"id","provider":"ask","modelId":"large"}')!.as_map()
		if tool == 'vroom.write' { args['action'] = 'set_provider' } else { args['prompt'] = 'Hello' }
		room.validate_args(args)!
		args['thinkingLevel'] = 'medium'
		args['runThinkingLevel'] = 'high'
		room.validate_args(args)!
		for key in ['thinkingLevel', 'runThinkingLevel'] {
			mut bad := args.clone()
			bad[key] = 'unknown'
			if _ := room.validate_args(bad) { assert false, key }
		}
	}
}
