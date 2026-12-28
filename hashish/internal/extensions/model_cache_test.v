module extensions

import hashish.internal.model { digest, encode, field, parse_json, string_list }
import hashish.internal.schema
import json2

const cache_worker = '{
	"productId":"dispatch","master":"master","agents":{"master":[]},
	"extensions":{"ext.model-test":{"protocol":1,"kind":"tool","digest":"DIGEST",
		"input":{"requestId":"string","prompt":"string","context":"object"},
		"output":{"text":"string","model":"string","inputTokens":"integer","outputTokens":"integer"}}},
	"tools":["ext.model-test"],"skills":{},"toolchains":["v-native","extension-v1"],
	"mcps":[],"productManagement":[],"directives":[]
}'

fn cache_manifest(candidate string) !Manifest {
	data := parse_json(candidate.replace('DIGEST', 'sha256:' + 'a'.repeat(64)))!.as_map()
	spec := schema.catalog_schema($embed_file('@VMODROOT/schemas/harness.schema.json').to_string())!
	spec.validate(data, 'cache')!
	return registry(data, string_list(data, 'tools'), string_list(data, 'toolchains'))!['ext.model-test']!
}

fn reviewed_cache(value json2.Any, ids []string) !Manifest {
	candidate := cache_worker.replace('"input":{', '"modelIds":' + json2.encode(ids) +
		',"promptCache":' + encode(value) + ',"input":{"modelId":"string",')
	return cache_manifest(candidate)!
}

fn test_cache_snapshots_match_live_pi_reader() ! {
	rows := parse_json($embed_file('@VMODROOT/hashish/internal/extensions/testdata/pi-model-policy.json').to_string())!.as_array()
	assert rows.len == 24
	for i, row in rows {
		data := row.as_map()
		ids := string_list(data, 'ids')
		worker := reviewed_cache(field(data, 'policy'), ids) or { return error('Snapshot ' + i.str() + ': ' + err.msg()) }
		offer := worker.cache_offer()
		expected := field(data, 'expected')
		assert worker.model_ids == ids
		assert digest(offer) == digest(expected), 'snapshot ${i}: ${encode(offer)}'
	}
}

fn test_cache_options_are_private_and_bound_to_worker_and_request_mode() ! {
	worker := reviewed_cache(parse_json('{"retention":"long","warm":true,"definitions":{"a":{"long":180}}}')!, ['a'])!
	input := parse_json('{"requestId":"q","context":{},"prompt":"Ready?","modelId":"a"}')!.as_map()
	assert worker.input_model(input)! == 'a'
	packet := worker.model_input(input, .generate)
	assert field(packet, 'promptCache') == parse_json('{"retention":"long","warm":true}')!
	assert 'promptCache' !in input
	assert field(packet, 'context') == field(input, 'context')
	assert worker.model_input(input, .poll) == input
	off := parse_json('{"retention":"none","warm":false}')!
	assert field(worker.model_input(input, .direct), 'promptCache') == off
	mut summary := input.clone()
	summary['context'] = {
		'purpose': json2.Any('summary')
	}
	assert field(worker.model_input(summary, .generate), 'promptCache') == off
	if _ := worker.input_model(packet) {
		assert false, 'client supplied host-only cache policy'
	}
	legacy := cache_manifest(cache_worker)!
	assert legacy.model_input(input, .generate) == input
}

fn test_cache_rejects_unlisted_models_malformed_tiers_and_invalid_modes() ! {
	for bad in ['null', '[]', '{"warm":0}', '{"retention":"none"}', '{"headers":{}}',
		'{"definitions":{"absent":{"short":300}}}', '{"definitions":{"a":{"short":0}}}',
		'{"definitions":{"a":{"short":1.5}}}', '{"definitions":{"a":{"other":7}}}',
		'{"definitions":{"a":{"long":2147483648}}}'] {
		if _ := reviewed_cache(parse_json(bad)!, ['a']) {
			assert false, bad
		}
	}
	if _ := cache_manifest(cache_worker.replace('"input":', '"promptCache":{},"input":')) {
		assert false, 'cache on legacy worker'
	}
}
