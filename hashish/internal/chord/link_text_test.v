module chord

import json2

// Exercise the public text boundary. Record all accepted invalid rows in a
// group before failing, so a change to the underlying JSON parser is visible.
fn link_refuse_text(inputs []string) {
	mut accepted := []string{}
	for text in inputs {
		if _ := decode_text(text.bytes()) {
			accepted << text
		}
	}
	assert accepted.len == 0, accepted.str()
}

fn test_link_text_rejects_wrong_or_overflowing_numbers() ! {
	mut invalid := []string{}
	for unit in ['true', 'null', '"1"', '[1]', '{}', '-1', '0.5', '1e-1', '9007199254740992',
		'9007199254740993', '9223372036854775808', '18446744073709551615', '18446744073709551616',
		'18446744073709551617', '-18446744073709551616', '1e309', '1e9999', '1e+999', 'NaN', 'Infinity',
		'-Infinity'] {
		invalid << '["R",' + unit + ']'
	}
	invalid << '["@",18446744073709551617,["a"]]'
	invalid << '["F",1,[18446744073709551616],0]'
	invalid << '["r",0,[18446744073709551616,{}]]'
	invalid << '["r",0,[0,null],[18446744073709551616]]'
	invalid << '["r",0,[0,1e309]]'
	link_refuse_text(invalid)
	maximum := '["R",9007199254740991]'.bytes()
	assert encode_text(decode_text(maximum)!)! == maximum
}

fn test_link_text_rejects_malformed_json_and_duplicate_fields() {
	link_refuse_text([
		'["p"][]',
		'["p"]true',
		'["p"] 1',
		'["p"]// hello',
		'["p"]/* comment */',
		'["p"]\x00',
		'["p",]',
		'["R",+1]',
		'["R",01]',
		'["R",0x10]',
		'["R",1.]',
		'["R",1e+]',
		'["R",.5]',
		'["V",{"key":1,}]',
		r'["V","\q"]',
		r'["V","\u12g0"]',
		r'["V","\ud800"]',
		r'["V","\udfff"]',
		r'["V",{"grant":true,"grant":false}]',
		r'["V",{"grant":true,"gr\u0061nt":false}]',
		r'["r",1,[0,{"nested":{"a":1,"\u0061":2}}]]',
		r'["c",1,0,0,null,null,{"trace":"a","\u0074race":"b"}]',
	])
}

fn test_link_text_rejects_invalid_utf8_and_raw_controls() ! {
	// A segment after the tuple may hold any byte. The same bytes in a
	// string in the tuple are subject to UTF-8 and JSON checks.
	for malformed in [[u8(0x80)], [u8(0xc0), 0x80], [u8(0xe2), 0x82], [u8(0xed), 0xa0, 0x80],
		[u8(0xf4), 0x90, 0x80, 0x80], [u8(0xff)]] {
		mut data := '["V","'.bytes()
		data << malformed
		data << '"]'.bytes()
		if _ := decode_text(data) {
			assert false, 'accepted invalid UTF-8 ' + malformed.hex()
		}
	}
	for c in 0 .. 32 {
		mut data := '["V","'.bytes()
		data << u8(c)
		data << '"]'.bytes()
		if _ := decode_text(data) {
			assert false, 'accepted raw control ' + c.str()
		}
	}
	valid := r'["V",{"nested":{"a":1},"a":"\t\n\"[],:{}\\"}]'
	assert encode_text(decode_text(valid.bytes())!)!.bytestr() == valid
}

fn test_link_text_rejects_malformed_trace_headers() ! {
	prefix := '["c",1,2,3,null,null,'
	hold := '["H",1,"t",1,"0123456789abcdef",[0,{}],["server",{}],null,null,null,null,'
	mut invalid := []string{}
	for carrier in ['[]', '42', '{"k":1}', '{"":""}', '{"a b":"ok"}', '{"@":"日本語"}',
		r'{"x":"line\r\nbreak"}', r'{"x\u0000":"ok"}', r'{"x":"\u007f"}',
		'{"' + 'k'.repeat(257) + '":"ok"}', '{"x":"' + 'a'.repeat(257) + '"}',
		'{"a":"","b":"","c":"","d":"","e":"","f":"","g":"","h":"","i":""}'] {
		invalid << prefix + carrier + ']'
		invalid << hold + carrier + ']'
	}
	link_refuse_text(invalid)
	limit := '{"' + 'k'.repeat(256) + '":"' + ' '.repeat(256) + '"}'
	valid := prefix + limit + ']'
	assert encode_text(decode_text(valid.bytes())!)!.bytestr() == valid
}

fn test_link_text_checks_segment_boundaries_and_declared_lengths() ! {
	link_refuse_text([
		'["c",1,0,0,null,[1],{}]\nx',
		'["r",1,[0,null],"1"]\nx',
		'["r",1,[0,null],[true]]\nx',
		'["r",1,[0,null],["1"]]\nx',
		'["r",1,[0,null],[4294967297]]\nx',
		'["r",1,[0,null],[9007199254740991]]',
		'["r",1,[0,null],[1,2]]\nxy',
		'["r",1,[0,null],[1,0]]\nxy',
		'["r",1,[0,null],[]]\nx',
		'["r",1,[0,null]]\nx',
		'["r",1,[0,null],[1]]x',
	])
	mut wire := '["r",1,[0,null],[1,0,2]]\n'.bytes()
	wire << [u8(0), 10, 255]
	valid := decode_text(wire)!
	assert valid.segments == [[u8(0)], []u8{}, [u8(10), 255]]
	assert encode_text(valid)! == wire
	for segments in [[[u8(0)], [u8(10), 255]], [[u8(0)], []u8{}, [u8(10)]],
		[[u8(0), 10], []u8{}, [u8(255)]]] {
		if _ := encode_text(LinkFrame{ tuple: valid.tuple, segments: segments }) {
			assert false, 'encoder ignored mismatched segment lengths'
		}
	}
}

fn test_link_text_rejects_invalid_envelopes() {
	link_refuse_text([
		'["C"]',
		'["@",0,["C"]]',
		'["@",1,["V",{}]]',
		'["@",1,["P"]]',
		'["@",1,["h",5,"0190f5a2-7c3e-7d4a-9b1c-2d3e4f5a6b7c"]]',
		'["h",5,"0190F5A2-7C3E-7D4A-9B1C-2D3E4F5A6B7C"]',
		'["h",5,"0190f5a2-7c3e-7d4a-9b1c-2d3e4f5a6b7c",0]',
		'["H",1,"t",1,"0123456789abcdef",[0,{}],["server",{}],{}]',
		'["H",1,"t",1,"0123456789ABCDEF",[0,{}],["server",{}]]',
		'["H",1,"' + 'é'.repeat(257) + '",1,"0123456789abcdef",[0,{}],["server",{}]]',
		'["a",0]',
		'["T",0,0]',
		'["T",0,17]',
		'["c",1,2,3,null,null,null,false]',
		'["e",1,{"kind":"plugin","message":"bad"}]',
		'["g",1,{"kind":"chord","error":{},"unexpected":true}]',
		'["r",0,[1,"YR=="]]',
		'["r",0,[1,"YQ"]]',
		'["s",[[1,[],[],[],[[0,-1]]]]]',
		'["b",[[1,[0,-1],[]]]]',
		'["E",[[1,0,-1,[0,null]]]]',
	])
}

fn test_link_text_enforces_item_depth_and_size_limits() {
	nested := '["V",' + '['.repeat(64) + '0' + ']'.repeat(64) + ']'
	many := '["V",[' + '0,'.repeat(max_link_items) + '0]]'
	oversized := '["p"]' + ' '.repeat(max_link_bytes - 4)
	for data in [nested, many, oversized] {
		if _ := decode_text(data.bytes()) {
			assert false, 'accepted over-limit frame'
		}
	}
	for value in [json2.Any(u64(9007199254740992)), json2.Any(max_u64), json2.Any(i64(-1)),
		json2.Any(0.125), json2.Any('1')] {
		if _ := encode_text(LinkFrame{ tuple: [json2.Any('R'), value] }) {
			assert false, 'encoded unsafe link counter'
		}
	}
}
