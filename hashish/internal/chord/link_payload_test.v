module chord

import encoding.hex
import hashish.internal.model
import json2

struct PayloadReference {
	revision string
	cases    []string
	parts    []PayloadSample
	bad      []string
}

struct PayloadSample {
	text     string
	marked   bool
	segments []string
}

fn test_payload_owner_replays_pinned_chord_values() ! {
	ref := json2.decode[PayloadReference]($embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-payload.json').to_string(), strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.len == 10 && ref.parts.len == 15 && ref.bad.len == 10
	for row in ref.parts {
		mut segments := [][]u8{}
		for s in row.segments { segments << hex.decode(s)! }
		plain := read_link_json(row.text.bytes())!
		p := PayloadPart{plain, segments, row.marked}
		value := p.resolve()!
		encoded := payload_part(value, row.marked)!
		assert model.encode(encoded.value) == row.text
		assert encoded.marked == row.marked && encoded.segments == segments
		for call in [true, false] {
			mut tuple := if call {
				[json2.Any('c'), json2.Any(1), json2.Any(2), json2.Any(3)]
			} else {
				[json2.Any('r'), json2.Any(1)]
			}
			offset := tuple.len
			tuple << origin_part(encoded.value, true)!
			if row.marked { tuple << json2.Any(segments.map(json2.Any(it.len))) }
			frame := LinkFrame{tuple, encoded.segments}
			for packet in [decode_binary(encode_binary(frame)!)!, decode_text(encode_text(frame)!)!] {
				assert packet.tuple.len == offset + 1 + int(row.marked)
				body := open_part(packet.tuple[offset], true, LinkPartLimits{})!
				restored := PayloadPart{body, packet.segments, row.marked}.resolve()!
				again := payload_part(restored, row.marked)!
				assert model.encode(again.value) == row.text && again.segments == segments
			}
		}
	}
	for text in ref.bad {
		p := PayloadPart{read_link_json(text.bytes())!, [[u8(33)]], true}
		if _ := p.resolve() { assert false, text }
	}
	assert model.encode(read_link_json('{"a":"é"}'.bytes())!) == '{"a":"é"}'
	for invalid in ['{'.bytes(), [u8(34), 255, 34]] {
		if _ := read_link_json(invalid) { assert false }
	}
	println('Matched 15 payloads through both codecs for calls and results, and all 10 malformed references.')
}

fn test_payload_segments_are_ordered_and_markers_do_not_alias_plain_fields() ! {
	first := [u8(1), 255]
	item := Payload({'meta': Payload('v1'), 'parts': Payload([Payload(first), Payload([]u8{})])})
	p := payload_part(item, true)!
	assert p.segments == [first, []u8{}]
	assert model.encode(p.value) == '{"meta":"v1","parts":[{"\$bytes":0},{"\$bytes":1}]}'
	if _ := payload_part(item, false) { assert false }
	plain := Payload({'nested': Payload([Payload({'\$bytes': Payload(0)})])})
	if _ := payload_part(plain, true) { assert false }
	assert model.encode(payload_part(plain, false)!.value) == '{"nested":[{"\$bytes":0}]}'
	value := read_link_json('[{"\$bytes":0},{"\$bytes":0}]'.bytes())!
	pair := PayloadPart{value, [first], true}.resolve()!
	assert pair is []Payload
	if pair is []Payload {
		a, b := pair[0], pair[1]
		if a is []u8 && b is []u8 {
			assert a == first && b == first
			assert a.data == b.data
		} else { assert false }
	}
	if _ := (PayloadPart{value, [first], false}).resolve() { assert false }
	if _ := (PayloadPart{value, [], true}).resolve() { assert false }
}

fn test_payload_limits_bound_both_directions() ! {
	mut deep := Payload(false)
	for _ in 0 .. 66 { deep = Payload([deep]) }
	if _ := payload_part(deep, true) { assert false }
	large := []u8{len: 2097153}
	if _ := payload_part(Payload([Payload(large),Payload(large)]), true) { assert false }
	if _ := (PayloadPart{json2.Any(0), [large,large], true}).resolve() { assert false }
	if _ := payload_part(Payload([]Payload{len: 65536, init: Payload(false)}), true) { assert false }
	text := 'abc'.repeat(10000)
	parts := payload_part(Payload({'large': Payload(text), 'data': Payload([u8(99)])}), true)!
	zipped := origin_part(parts.value, true)!
	assert zipped.as_array()[0].i64() == 1
	after := PayloadPart{open_part(zipped, true, LinkPartLimits{})!, parts.segments, true}.resolve()!
	assert payload_part(after, true)!.segments == [[u8(99)]]
}
