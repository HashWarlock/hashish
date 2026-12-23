module chord

import hashish.internal.contracts
import json2

fn test_origin_part_requires_strictly_smaller_wire_bytes() {
	assert contracts.link_deflate(16385, 16384, true)
	assert !contracts.link_deflate(16385, 16385, true)
	assert !contracts.link_deflate(16385, 16386, true)
	assert !contracts.link_deflate(16385, 0, true)
}

fn test_origin_part_threshold_counts_encoded_json_bytes_and_roundtrips() ! {
	plain := json2.Any('a'.repeat(16382))
	assert origin_part(plain, true)!.as_array()[0].i64() == 0
	above := json2.Any('a'.repeat(16383))
	assert origin_part(above, false)!.as_array()[0].i64() == 0
	packed := origin_part(above, true)!
	assert packed.as_array()[0].i64() == 1
	// Pinned V level-1 output independently opened by Node zlib.inflateRawSync
	// as JSON.stringify('a'.repeat(16383)). No Node installation needed in CI.
	assert packed.as_array()[1].str() == '7dCxAAAAAAIwl8zylwijZ0NYigEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMGDAgAEDBgwYMPAeyAA='
	assert packed == origin_part(above, true)!
	assert open_part(packed, true, LinkPartLimits{})! == above
	// UTF-16 unit counts and unescaped input lengths both miss the cutoff.
	for value in ['é'.repeat(8192), '😀'.repeat(4096), '\n'.repeat(8192)] {
		payload := origin_part(json2.Any(value), true)!
		assert payload.as_array()[0].i64() == 1
		frame := LinkFrame{ tuple: [json2.Any('r'), json2.Any(0), payload] }
		for decoded in [decode_text(encode_text(frame)!)!, decode_binary(encode_binary(frame)!)!] {
			assert link_json(decoded.tuple[2])! == link_json(payload)!
			assert open_part(decoded.tuple[2], true, LinkPartLimits{})!.str() == value
		}
	}
}

fn part_test_deflated(data string) json2.Any {
	return json2.Any([json2.Any(1), json2.Any(data)])
}

fn part_test_error(part json2.Any, limits LinkPartLimits, expected string) {
	if _ := open_part(part, true, limits) {
		assert false, 'Accepted invalid or oversized part'
	} else {
		assert err.msg() == expected
	}
}

fn test_open_part_reads_independent_node_streams_and_checks_limits() ! {
	// Node zlib.deflateRawSync(Buffer.from(text), {level:1}).toString('base64')
	// for 0, {"k":"é😀"} and JSON.stringify('a'.repeat(65536)), respectively.
	one := part_test_deflated('MwAA')
	assert open_part(one, true, LinkPartLimits{ wire: 3, decoded: 1 })!.int() == 0
	part_test_error(one, LinkPartLimits{ wire: 2, decoded: 0 }, link_wire_limit_error)
	part_test_error(one, LinkPartLimits{ decoded: 0 }, link_decoded_limit_error)
	if _ := open_part(one, false, LinkPartLimits{}) {
		assert false, 'Inflated a part without compression enabled'
	}
	other := part_test_deflated('q1bKVrJSOrzyw/wZDUq1AA==')
	decoded := open_part(other, true, LinkPartLimits{ wire: 16, decoded: 14 })!
	assert link_json(decoded)! == '{"k":"é😀"}'
	part_test_error(other, LinkPartLimits{ wire: 15 }, link_wire_limit_error)
	part_test_error(other, LinkPartLimits{ decoded: 13 }, link_decoded_limit_error)
	large := part_test_deflated('7dCBAAAAAMMgl5vNX+IihdDCgAED' + 'BgwYMGDAgAED'.repeat(31) + 'BgxUOw==')
	for cap in [0, 1, 32767, 32768, 65536, 65537] {
		part_test_error(large, LinkPartLimits{ decoded: cap }, link_decoded_limit_error)
	}
	assert open_part(large, true, LinkPartLimits{ wire: 304, decoded: 65538 })!.str() == 'a'.repeat(65536)
}

fn test_open_part_caps_default_inflation_at_four_mib() ! {
	// Independent Node level-9 streams for JSON.stringify('a'.repeat(size - 2)).
	// Both occupy 4083 wire bytes. The second expands one byte past the cap.
	prefix := '7cGBAAAAAAIgl832lxjkKgU' + 'A'.repeat(5417)
	fits := part_test_deflated(prefix + 'uJYB')
	assert open_part(fits, true, LinkPartLimits{})!.str().len == max_link_bytes - 2
	part_test_error(part_test_deflated(prefix + '+JYB'), LinkPartLimits{}, link_decoded_limit_error)
}

fn test_open_part_plain_size_limit_and_bad_configuration() ! {
	assert LinkPartLimits{}.wire == 4194304 && LinkPartLimits{}.decoded == 4194304
	plain := origin_part(json2.Any('é😀'), false)!
	assert open_part(plain, false, LinkPartLimits{ wire: 8, decoded: 8 })!.str() == 'é😀'
	part_test_error(plain, LinkPartLimits{ wire: 7, decoded: 7 }, link_wire_limit_error)
	part_test_error(plain, LinkPartLimits{ wire: 8, decoded: 7 }, link_decoded_limit_error)
	for limits in [LinkPartLimits{ wire: -1 }, LinkPartLimits{ decoded: -1 },
		LinkPartLimits{ wire: 4194305 }, LinkPartLimits{ decoded: 4194305 }] {
		part_test_error(plain, limits, 'Invalid link part limits')
	}
	if _ := origin_part(json2.Any('x'.repeat(max_link_bytes)), true) {
		assert false, 'Compression bypassed the original JSON limit'
	}
}

fn test_open_part_rejects_corrupt_streams_trailing_data_and_invalid_decoded_json() ! {
	for raw in ['[]', 'null', '[true,0]', '[2,""]', '[1,null]', '[1,0]', '[0,0,1]'] {
		part_test_error(link_parse(raw.bytes())!, LinkPartLimits{}, 'Invalid link part')
	}
	for data in ['AA', 'AB==', '!private', 'MwAA\n'] {
		part_test_error(part_test_deflated(data), LinkPartLimits{}, 'Invalid link part base64')
	}
	for data in ['', 'Bw==', 'MwA=', 'eAEzAAAAMQAx'] {
		part_test_error(part_test_deflated(data), LinkPartLimits{}, 'Invalid raw DEFLATE link part')
	}
	for data in ['MwAAAA==', 'MwAAMwAA'] {
		part_test_error(part_test_deflated(data), LinkPartLimits{}, 'Trailing link part bytes')
	}
	// Valid raw streams from Node containing invalid UTF-8, truncated JSON,
	// and duplicate keys. Protocol validation applies after bounded inflation.
	for data in ['U/qvBAA=', 'qwYA', 'q1ZKVLIy1AGRRrUA'] {
		if _ := open_part(part_test_deflated(data), true, LinkPartLimits{}) {
			assert false, 'Accepted malformed compressed JSON'
		}
	}
}
