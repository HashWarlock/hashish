module chord

import encoding.hex
import json2

fn binary_case(source string) !LinkFrame {
	return LinkFrame{ tuple: link_parse(source.bytes())!.as_array() }
}

fn binary_refuse(bytes []u8) {
	if _ := decode_binary(bytes) {
		assert false, 'Accepted an invalid binary frame'
	}
}

fn test_binary_canonical_fields_and_safe_varints() ! {
	for wire_hex, source in {
		'02ffffffffffffff0f':   '["R",9007199254740991]'
		'8dac02':               '["@",300,["a"]]'
		'adac028001':           '["@",300,["a",128]]'
		'2300000000':           '["c",0,0,0,null,null,null,true]'
		'06010000030103010205': '["s",[[0,[],[],[3],[[2,5]]]]]'
		'05010000000105':       '["b",[[0,[],[],[],5]]]'
		'08000101':             '["r",0,[1,""]]'
		'0800030100':           '["r",0,[1,""],[]]'
		'080003010100':         '["r",0,[1,""],[0]]'
	} {
		frame := decode_binary(hex.decode(wire_hex)!)!
		assert link_json(json2.Any(frame.tuple))! == source
		assert hex.encode(encode_binary(frame)!) == wire_hex
	}
	// Pi accepts padded safe varints and suppresses empty trailing fields.
	for wire_hex, canonical in {
		'028080808080808000': '0200'
		'05010000000100':     '050100000000'
		'06010000030000':     '0601000000'
	} {
		frame := decode_binary(hex.decode(wire_hex)!)!
		assert hex.encode(encode_binary(frame)!) == canonical
	}
}

fn test_binary_validates_payload_ownership_and_lengths() ! {
	// A deflated part with arbitrary bytes passes through without evaluation.
	mut bytes := [u8(8), 1, 3, 5, 0xff, 0x00, 3, 2, 0, 1, 0x00, 0x0a, 0x80]
	frame := decode_binary(bytes)!
	expected := bytes.clone()
	bytes[10] = 77
	assert frame.segments == [[u8(0), 10], []u8{}, [u8(128)]]
	assert encode_binary(frame)! == expected
	for end in 0 .. expected.len {
		binary_refuse(expected[..end])
	}
	mut extra := expected.clone()
	extra << u8(0)
	binary_refuse(extra)
	if _ := encode_binary(LinkFrame{ tuple: frame.tuple, segments: [[u8(1)], []u8{}, [u8(2), 3]] }) {
		assert false, 'Accepted a segment table with mismatched lengths'
	}
}

fn test_binary_refuses_invalid_flags_counts_utf8_and_json() ! {
	binary_refuse([])
	for source in [
		'14', // Out of range kind.
		'4f027b7d', // Trace on a ping.
		'8f01', // Origin on a ping.
		'0e', // Closed without origin.
		'8e00', // Zero origin.
		'2200', // Old-work flag on release.
		'2d00', // Zero event ack count.
		'43046e756c6c00000000', // A trace explicitly present as null.
		'028080808080808010', // 2^53.
		'02808080808080808000', // Ninth byte.
		'080002', // Segments with no part.
		'080004', // Unknown payload bit.
		'08000100', // Empty JSON part.
		'08000102ff', // Invalid UTF-8 in a plain part.
		'080001027b', // Truncated JSON in a plain part.
		'0800030101ffffffffffffff0f', // Impossible segment length.
		'070004', // Unknown cause.
		'06ffffffffffffff0f', // Impossible hold count.
		'0501000000ffffffffffffff0f', // Packed failure count.
		'1201000000', // Fewer bytes than one event.
		'11ffffffffffffff0f', // Impossible JSON length.
		'110d7b2261223a312c2261223a327d', // Duplicate key in revocation.
	] {
		binary_refuse(hex.decode(source)!)
	}
	// Test optional flags against a structurally complete hold.
	hold := binary_case('["H",0,"X",1,"123456789abcdef0",[0,null],["a",{}]]')!
	mut bytes := encode_binary(hold)!
	bytes[3] = 0xff
	binary_refuse(bytes)
	bytes[3] = 0x58
	bytes[bytes.len - 1] = 64
	binary_refuse(bytes)
	bytes[bytes.len - 1] = 1
	bytes << [u8(4), 110, 117, 108, 108]
	binary_refuse(bytes)
}

fn test_binary_refuses_bad_outbound_fields() ! {
	for source in [
		'[]',
		'["@ ",1,["a"]]',
		'["@",1,["p"]]',
		'["r",0,[1,"AA"]]',
		'["r",0,[1,"AB=="]]',
		'["r",0,[2,"AA=="]]',
		'["b",[[0,[],[[0]]]]]',
		'["s",[[0,[],[],[],[[0]]]]]',
		'["E",[[0,1,2]]]',
		'["c",0,0,0,null,[],null,true]',
		'["h",1,"invalid"]',
		'["f",0,"t",{"kind":"chord","error":null},9007199254740991]',
	] {
		if _ := encode_binary(binary_case(source)!) {
			assert false, 'Accepted an invalid outbound frame'
		}
	}
	delay := binary_case('["f",0,"w",{"kind":"chord","error":null},9007199254740990]')!
	frame := decode_binary(encode_binary(delay)!)!
	assert frame.tuple[4].i64() == binary_max_integer - 1
}

fn test_binary_limits_before_allocating_and_exact_frame_bound() ! {
	// The following set count fits the remaining bytes but exceeds the item cap.
	mut indexes := [u8(19), 0, 0x81, 0x80, 0x04]
	indexes << []u8{len: max_link_items + 2}
	binary_refuse(indexes)
	// Two individually permitted lists can exhaust the common allowance.
	mut reader := BinaryReader{ data: []u8{len: max_link_items} }
	assert reader.checked_count(max_link_items - 1, 1)! == max_link_items - 1
	if _ := reader.checked_count(2, 1) {
		assert false, 'Reset the item budget at a nested list'
	}
	// Result, id, payload flags, empty deflated part, one length, four-byte length.
	for n in [max_link_bytes - 9, max_link_bytes - 8] {
		shape := binary_case('["r",0,[1,""],[' + n.str() + ']]')!
		frame := LinkFrame{ tuple: shape.tuple, segments: [[]u8{len: n}] }
		if n == max_link_bytes - 9 {
			mut bytes := encode_binary(frame)!
			assert bytes.len == max_link_bytes
			assert decode_binary(bytes)!.segments[0].len == n
			bytes << u8(0)
			binary_refuse(bytes)
		} else if _ := encode_binary(frame) {
			assert false, 'Accepted an oversized outbound frame'
		}
	}
}
