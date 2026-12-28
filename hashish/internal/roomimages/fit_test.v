module roomimages

import encoding.base64
import encoding.binary
import hashish.internal.contracts
import hashish.internal.model { encode, parse_json, str_field }
import json2
import os
import time

fn fixtures() !map[string]json2.Any {
	root := parse_json(os.read_file(os.join_path(os.dir(@FILE), 'testdata', 'pi-images.json'))!)!.as_map()
	assert str_field(root, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert str_field(root, 'photon') == '0.3.3'
	return root
}

fn text_block(value string) json2.Any {
	return {'type': json2.Any('text'), 'text': value}
}

fn test_pi_images_with_photon_and_outer_tool_hook() ! {
	f := fixtures()!
	inputs := f['inputs']!.as_map()
	cases := f['cases']!.as_array()
	assert inputs.len == 28 && cases.len == 38
	for sample in cases {
		row := sample.as_map()
		name := str_field(row, 'name')
		config := row['limits']!.as_map()
		limits := Limits{config['maxWidth']!.int(), config['maxHeight']!.int(), config['maxBytes']!.int()}
		mut content := [text_block('before')]
		mut originals := []string{}
		for key in row['ids']!.as_array() {
			id := key.str()
			item := inputs[id]!
			content << item
			originals << str_field(item.as_map(), 'data')
			content << text_block('after ' + id)
		}
		got := blocks(content, limits)!
		assert got.changed == row['changed']!.bool(), name
		assert got.notes == row['notes']!.as_array().map(it.str()), name + got.notes.str()
		expected := row['shown']!.as_array()
		assert got.content.len == expected.len, name
		for i, block in got.content {
			want := expected[i]
			if want is string {
				assert encode(block) == encode(text_block(want)), name
				continue
			}
			value, target := block.as_map(), want.as_map()
			assert str_field(value, 'type') == 'image'
			mime := str_field(value, 'mimeType')
			assert mime == str_field(target, 'mimeType'), name
			data := str_field(value, 'data')
			assert (data in originals) == target['unchanged']!.bool(), name
			assert data.len <= limits.max_bytes, name
			bytes := base64.decode_strict(data)!
			h := header(bytes)!
			assert h.orientation == 1 && h.mime == mime, name
			pic := decode(h, bytes)!
			assert pic.width == target['width']!.int() && pic.height == target['height']!.int(), name
			if name.starts_with('exif-') {
				mut colors := []int{}
				for y := 8; y < pic.height; y += 16 {
					for x := 8; x < pic.width; x += 16 {
						at := 4 * (y * pic.width + x)
						mut color := 0
						for c in 0 .. 3 {
							color = 2 * color + if pic.rgba[at + c] > 127 { 1 } else { 0 }
						}
						colors << color
					}
				}
				assert colors == target['colors']!.as_array().map(it.int()), name
			}
		}
		prior := json2.Any({'severity': json2.Any('info'), 'code': 'test', 'message': 'prior'})
		tool := json2.Any({'output': json2.Any(content), 'diagnostics': [prior]})
		original := encode(tool)
		outer := after_tool(tool, false, limits)!.as_map()
		assert encode(outer['output']!) == encode(json2.Any(got.content)), name
		diagnostics := outer['diagnostics']!.as_array()
		assert encode(diagnostics[0]) == encode(prior)
		if got.notes.len == 0 {
			assert diagnostics.len == 1
		} else {
			assert diagnostics.len == 2
			note := diagnostics[1].as_map()
			assert str_field(note, 'severity') == 'info' && str_field(note, 'code') == 'image'
			assert str_field(note, 'message') == got.notes.join(' ')
		}
		assert encode(after_tool(tool, true, limits)!) == original
		assert encode(tool) == original
	}
}

fn test_bounded_decoding_and_failed_preparation() ! {
	inputs := fixtures()!['inputs']!.as_map()
	for key in ['small', 'jpeg', 'gif', 'webp', 'bitmap', 'turned', 'webp-bare'] {
		src := inputs[key]!.as_map()
		data := base64.decode_strict(str_field(src, 'data'))!
		for i in 0 .. data.len {
			attempt := prepare(data[..i], str_field(src, 'mimeType'), Limits{})
			assert attempt.data == '' && attempt.notes.len == 1, '${key} ${i}'
		}
	}
	mut bytes := base64.decode_strict(str_field(inputs['small']!.as_map(), 'data'))!
	bytes[34] ^= 1
	assert prepare(bytes, 'image/png', Limits{}).data == ''
	bytes[16] = 255
	if _ := header(bytes) { assert false }
	for limits in [Limits{max_width:0}, Limits{max_height:16385}, Limits{max_bytes:0},
		Limits{max_bytes:27962029}] {
		if _ := blocks([inputs['small']!], limits) { assert false }
	}
	unsafe_name := 'private/trace'
	input := json2.Any({'type': json2.Any('image'), 'data': '%%%', 'mimeType': unsafe_name})
	output := after_tool(json2.Any({'output': json2.Any([input])}), false, Limits{})!
	assert !encode(output).contains(unsafe_name) && !encode(output).contains('%%%')
	assert output.as_map()['diagnostics']!.as_array().len == 1
	five := blocks([]json2.Any{len:5, init: inputs['small']!}, Limits{})!
	assert five.content.len == 4 && five.notes.len == 1
}

fn test_wire_boundaries_quality_order_and_actual_retries() ! {
	assert contracts.image_pixels(16384, 1024) == 16777216
	assert contracts.image_pixels(16384, 1025) == 0
	assert contracts.image_pixels(16385, 1) == 0
	assert !contracts.image_buffer(8, true, false, 32)
	assert !contracts.image_buffer(8, true, true, 31)
	assert contracts.image_base64(20971520) == 27962028
	assert contracts.image_base64(20971521) == -1
	for i in 1 .. 4097 {
		assert contracts.image_base64(i) == base64.encode([]u8{len:i}).len
	}
	order := [0, 1, 2, 3, 4, 5]
	assert order.map(contracts.image_candidate(it, false)) == [0, 80, 70, 55, 40, -1]
	assert order.map(contracts.image_candidate(it, true)) == [80, 70, 55, 40, 0, -1]
	for n in 1 .. 16385 {
		mut edge := n
		mut steps := 0
		for edge > 1 {
			edge = contracts.image_smaller(edge)
			steps++
			assert steps < 36
		}
		assert edge == 1
	}
	inputs := fixtures()!['inputs']!.as_map()
	noise := base64.decode_strict(str_field(inputs['noise']!.as_map(), 'data'))!
	result := prepare(noise, 'image/png', Limits{max_bytes: 1000})
	assert result.data.len > 0 && result.data.len <= 1000
	assert header(base64.decode_strict(result.data)!)!.size.width < 64
	assert result.notes.last().contains('Multiply coordinates')
	small := str_field(inputs['small']!.as_map(), 'data')
	bytes := base64.decode_strict(small)!
	assert prepare(bytes, 'image/png', Limits{max_bytes: small.len}).data == small
	assert prepare(bytes, 'image/png', Limits{max_bytes: small.len-1}).data != small
}

fn test_pixel_preparation_timings() ! {
	if os.getenv('VROOM_IMAGE_BENCH') != '1' { return }
	inputs := fixtures()!['inputs']!.as_map()
	for key in ['wide', 'turned', 'noise', 'damaged'] {
		bytes := base64.decode_strict(str_field(inputs[key]!.as_map(), 'data'))!
		mime := str_field(inputs[key]!.as_map(), 'mimeType')
		limits := Limits{max_width: 200, max_bytes: 8000}
		mut ns := []i64{}
		mut reference := ''
		for i in 0 .. 110 {
			timer := time.new_stopwatch()
			result := prepare(bytes, mime, limits)
			elapsed := timer.elapsed().nanoseconds()
			assert (result.data == '') == (key == 'damaged') && result.data.len <= limits.max_bytes
			if i == 0 { reference = result.data }
			assert reference == result.data
			if i >= 10 { ns << elapsed }
		}
		println('Image samples ${key} ${ns}')
	}
}

fn test_gif_and_webp_frame_and_payload_bounds() ! {
	inputs := fixtures()!['inputs']!.as_map()
	single := base64.decode_strict(str_field(inputs['gif']!.as_map(), 'data'))!
	mut oversized := single.clone()
	oversized[32] = 255
	oversized[33] = 255
	assert prepare(oversized, 'image/gif', Limits{}).data == ''
	mut partial := single.clone()
	partial[6] = 2
	partial[32] = 2
	assert prepare(partial, 'image/gif', Limits{}).data == ''
	mut bad_code := single.clone()
	bad_code[bad_code.len - 3] = 0
	assert prepare(bad_code, 'image/gif', Limits{}).data == ''
	animated := base64.decode_strict(str_field(inputs['animated-webp']!.as_map(), 'data'))!
	mut oversized_frame := animated.clone()
	oversized_frame[58] = 0xff
	assert prepare(oversized_frame, 'image/webp', Limits{}).data == ''
	mut inconsistent := animated.clone()
	inconsistent[24] = 255
	inconsistent[25] = 255
	assert prepare(inconsistent, 'image/webp', Limits{}).data == ''
	first := prepare(animated, 'image/webp', Limits{max_width:2})
	decoded := base64.decode_strict(first.data)!
	post := decode(header(decoded)!, decoded)!
	assert post.width == 2 && post.height == 1 && post.rgba[0] > 200 && post.rgba[2] < 30
}

fn test_large_local_chart() ! {
	if os.getenv('VROOM_IMAGE_LARGE') != '1' { return }
	// Expand the valid four-pixel BMP fixture into a wide synthetic chart.
	inputs := fixtures()!['inputs']!.as_map()
	bmp := base64.decode_strict(str_field(inputs['bitmap']!.as_map(), 'data'))!
	for w in [1920, 4096] {
		h := if w == 1920 { 1080 } else { 2048 }
		mut chart := []u8{len:54 + 3 * w * h}
		copy(mut chart, bmp[..54])
		binary.little_endian_put_u32_at(mut chart, u32(chart.len), 2)
		binary.little_endian_put_u32_at(mut chart, u32(w), 18)
		binary.little_endian_put_u32_at(mut chart, u32(h), 22)
		binary.little_endian_put_u32_at(mut chart, u32(chart.len - 54), 34)
		if chart.len > 20971520 {
			assert prepare(chart, 'image/bmp', Limits{}).data == ''
			println('Oversize input omitted at ${chart.len} bytes')
			continue
		}
		for y in 0 .. h {
			for x in 0 .. w {
				at := 54 + 3 * (y * w + x)
				chart[at] = u8(x / 8)
				chart[at+1] = u8(y / 8)
				chart[at+2] = 220
			}
		}
		timer := time.new_stopwatch()
		answer := prepare(chart, 'image/bmp', Limits{max_width:960,max_height:540})
		elapsed := timer.elapsed().nanoseconds()
		assert answer.notes.len == 2 && answer.data.len <= 4718592
		bytes := base64.decode_strict(answer.data)!
		result := decode(header(bytes)!, bytes)!
		assert result.width == 960 && result.height == 540
		println('Large sample ${w}x${h} took ${elapsed} ns and returned ${answer.data.len} base64 bytes')
	}
}
