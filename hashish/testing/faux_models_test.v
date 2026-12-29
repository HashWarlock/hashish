module testing

import encoding.base64
import hashish.internal.model { field, parse_json, render, str_field }
import json2
import time

fn typed_fixture() !map[string]json2.Any {
	text := $embed_file('@VMODROOT/hashish/testing/testdata/pi-testing.json').to_string()
	root := parse_json(text)!.as_map()
	assert str_field(root, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return field(root, 'typed').as_map()
}

fn compare_typed(got json2.Any, want json2.Any, began i64) {
	mut row := got.as_map().clone()
	stamp := field(row, 'timestamp').i64()
	assert stamp >= began && stamp <= time.now().unix_milli()
	row['timestamp'] = field(want.as_map(), 'timestamp')
	assert render(json2.Any(row), .canonical) == render(want, .canonical)
}

fn test_faux_provider_catalog_png_batch_and_active_turn() ! {
	pin := typed_fixture()!
	host := test_server(Options{ plugins: [test_model_provider()] })!
	defer { host.close() or {} }
	h := test_harness(host, HarnessOptions{})!
	defer { h.close() or {} }
	models := h.faux_models()!
	assert models.len == 4
	assert render(json2.Any(models), .canonical) == render(field(pin, 'models'), .canonical)
	h.respond(['approved'])!
	h.submit('review', 'Review the pending release')!
	before := render(h.view()!, .canonical)
	began := time.now().unix_milli()
	picture := h.generate_images('faux-image', 'Billing')!
	compare_typed(picture, field(pin, 'image'), began)
	raw := picture.as_map()['output']!.as_array()[0].as_map()['data']!.str()
	content := base64.decode(raw)
	assert content[0..8].hex() == '89504e470d0a1a0a'
	assert content[16..24].hex() == '0000000100000001'
	kinds := ['bool', 'score', 'choice', 'choice']
	batches := field(pin, 'batches').as_array()
	assert batches.len == 3
	for sample in batches {
		row := sample.as_map()
		mut questions := []ClassifierQuestion{}
		for i, id in field(row, 'ids').as_array() {
			questions << ClassifierQuestion{
				id:      id.str()
				kind:    kinds[i]
				choices: if i == 2 { ['yes', 'no'] } else { []string{} }
			}
		}
		response := h.classify_batch('faux-classifier', questions)!
		compare_typed(response, field(row, 'result'), began)
	}
	assert render(h.view()!, .canonical) == before
	generation := h.fixture_generation(1, 'faux-image', 0)!
	h.restart()!
	mut stale := false
	h.check_response(generation, 1, 'faux-image', 0) or { stale = true }
	assert stale
	compare_typed(h.generate_images('faux-image', 'after restart')!, field(pin, 'image'), began)
	assert h.settle('review')! == 'approved'
	println('Matched four model definitions, a 1x1 PNG and three classifier batches. The pending request recovered unchanged.')
}

fn test_typed_refusals_and_bounds() ! {
	plain := test_server(Options{})!
	defer { plain.close() or {} }
	if _ := test_harness(plain, HarnessOptions{}) {
		assert false
	}
	host := test_server(Options{ plugins: [test_model_provider()] })!
	defer { host.close() or {} }
	h := test_harness(host, HarnessOptions{})!
	defer { h.close() or {} }
	if _ := h.generate_images('faux-classifier', '') {
		assert false
	}
	if _ := h.generate_images('faux-image', 'a'.repeat(32769)) {
		assert false
	}
	if _ := h.classify_batch('faux-image', []) {
		assert false
	}
	q := ClassifierQuestion{ id: 'review', kind: 'bool' }
	for bad in [[q, q], [ClassifierQuestion{ ...q, id: '' }],
		[ClassifierQuestion{ ...q, kind: 'other' }], [ClassifierQuestion{ ...q, choices: ['extra'] }],
		[ClassifierQuestion{ ...q, kind: 'choice', choices: ['x'.repeat(257)] }],
		[ClassifierQuestion{ ...q, kind: 'choice', choices: []string{len: 65, init: 'x'} }]] {
		if _ := h.classify_batch('faux-classifier', bad) {
			assert false
		}
	}
	mut many := []ClassifierQuestion{len: 65, init: ClassifierQuestion{ ...q, id: 'q' + index.str() }}
	if _ := h.classify_batch('faux-classifier', many) {
		assert false
	}
	many.pop()
	result := h.classify_batch('faux-classifier', many)!
	assert result.as_map()['answers']!.as_map().len == 64
	h.close()!
	if _ := h.faux_models() {
		assert false
	}
	if _ := h.generate_images('faux-image', '') {
		assert false
	}
	if _ := h.classify_batch('faux-classifier', []) {
		assert false
	}
}

@[heap]
struct NestedFaux {
mut:
	harness ?Harness
	count   int
}

fn test_tool_can_use_the_model_without_reentering_the_turn_lock() ! {
	mut binding := &NestedFaux{}
	probe := Tool{
		name:        'preview'
		replay_safe: true
		accept:      fn (_ json2.Any) bool { return true }
		execute:     fn [mut binding] (_ string, _ json2.Any) !json2.Any {
			h := binding.harness or { return error(unavailable) }
			picture := h.generate_images('faux-image', 'preview')!
			data := picture.as_map()['output']!.as_array()[0].as_map()['mimeType']!.str()
			binding.count++
			return {
				'text': json2.Any(data)
			}
		}
	}
	host := test_server(Options{ plugins: [test_model_provider(),
		Plugin{ name: 'preview', tools: [probe] }] })!
	defer { host.close() or {} }
	h := test_harness(host, HarnessOptions{ plugins: ['preview'] })!
	binding.harness = h
	h.respond([call_answer('preview', map[string]json2.Any{})!, 'complete'])!
	h.submit('asset', 'Check preview')!
	h.step()!
	h.step()!
	h.restart()!
	assert h.settle('asset')! == 'complete'
	assert h.results()!.last().text == 'image/png'
	assert binding.count == 1
	binding.harness = none
	h.close()!
	println('The Durable tool called the image fixture once and reused its receipt on restart.')
}
