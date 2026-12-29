module roomimages

import encoding.base64
import hashish.internal.model
import json2

fn test_direct_worker_processor_handles_declared_types_and_dimensions() ! {
	fixture := model.parse_json($embed_file('testdata/pi-processor.json').to_string())!.as_map()
	assert fixture['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && fixture['photon']!.str() == '0.3.3'
	inputs := model.parse_json($embed_file('testdata/pi-images.json').to_string())!.as_map()['inputs']!.as_map()
	cases := fixture['prepared']!.as_array()
	assert cases.len == 35
	mut skipped := 0
	for test in cases {
		row := test.as_map()
		name := row['name']!.str()
		input := inputs[row['id']!.str()]!.as_map()
		original := input['data']!.str()
		raw := base64.decode_strict(original)!
		config := row['limits']!.as_map()
		limits := Limits{config['maxWidth']!.int(), config['maxHeight']!.int(), config['maxBytes']!.int()}
		want := row['result']!
		got := process(raw, input['mimeType']!.str(), limits)
		if want is json2.Null {
			assert got is json2.Null, name
			skipped++
			continue
		}
		if got !is map[string]json2.Any { return error('unexpected omission ' + name) }
		mut normalized := got.as_map().clone()
		data := normalized['data']!.str()
		assert data.len > 0 && data.len <= limits.max_bytes
		normalized.delete('data')
		normalized['unchanged'] = data == original
		assert model.render(normalized, .canonical) == model.render(want, .canonical), name
		encoded := base64.decode_strict(data)!
		info := header(encoded)!
		assert info.mime == normalized['mimeType']!.str()
		assert info.size.width <= limits.max_width && info.size.height <= limits.max_height
		if resize := normalized['resized'] {
			size := resize.as_map()['to']!.as_map()
			assert info.size.width == size['width']!.int() && info.size.height == size['height']!.int()
		}
	}
	assert skipped == 3
	assert process([], 'image/png', Limits{}) is json2.Null
	assert process([u8(0)], 'private mime', Limits{}) is json2.Null
	println('Image processor | 35 Pi calls, 32 prepared, 3 omitted, type and size metadata matched')
}
