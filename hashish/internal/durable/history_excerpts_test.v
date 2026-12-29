module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2

fn expand_quotes(value json2.Any) json2.Any {
	if value is map[string]json2.Any {
		if 'repeat' in value {
			n := field(value, 'repeat').int()
			assert n > 0 && n <= 50200
			return json2.Any('x'.repeat(n))
		}
		mut obj := map[string]json2.Any{}
		for name, child in value { obj[name] = expand_quotes(child) }
		return json2.Any(obj)
	}
	if value is []json2.Any { return json2.Any(value.map(expand_quotes(it))) }
	return value
}

fn test_pi_history_quotes_omit_tool_payloads_and_mention_expansions() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-history-quotes.json').to_string()
	data := expand_quotes(parse_json(raw)!).as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(data, 'cases').as_array()
	assert cases.len == 11
	for i, item in cases {
		observed := render_history(1, field(item.as_map(), 'rows').as_array())!
		assert !encode(observed).contains('private sentinel')
		expected := field(item.as_map(), 'expected')
		assert render(observed, .canonical) == render(expected, .canonical), 'Pi excerpt case ${i}'
	}
}

fn test_history_quotes_reject_mixed_conversations_reordering_and_invalid_sender_counts() ! {
	input := '{"conversationId":1,"id":1,"kind":"pi.harness.input","data":{"author":{"kind":"person","name":"Casey"},"mentions":[{"blocks":1}]},"model":[{"role":"user","content":[{"type":"text","text":"sender"},{"type":"text","text":"Yes"},{"type":"text","text":"secret"}]}]}'
	entry := parse_json(input)!
	page := render_history(1, [entry])!
	assert encode(page).contains('Yes')
	assert !encode(page).contains('secret')
	for bad in [input.replace('"blocks":1', '"blocks":9'), input.replace('"blocks":1', '"blocks":-2'),
		input.replace('"blocks":1', '"blocks":"one"'), input.replace('"person"', '"invalid"'),
		input.replace('"conversationId":1', '"conversationId":2'), input.replace('"id":1', '"id":0')] {
		if _ := render_history(1, [parse_json(bad)!]) {
			assert false
		}
	}
	if _ := render_history(1, [entry, entry]) {
		assert false
	}
	assert quote_clip('a🙂z', 2) == 'a'
	assert quote_clip('a🙂z', 3) == 'a🙂'
}
