module chord

// Native port of Pi packages/chord/src/link/binary.ts (MIT, see docs/vroom/PI-LICENSE).
// Keep the byte order independent of the text codec's spelling and declaration order.
import hashish.internal.contracts
import json2

const binary_tags = ['h', 'H', 'R', 'c', 'x', 'b', 's', 'f', 'r', 'e', 'g', 'T', 'l', 'a', 'C',
	'p', 'P', 'V', 'E', 'F']
const binary_causes = ['t', 'b', 'w', 'd']
const binary_origin = u8(0x80)
const binary_trace = u8(0x40)
const binary_old = u8(0x20)
const binary_max_integer = i64(9007199254740991)

fn binary_present(fields []json2.Any, index int) bool {
	return index < fields.len && fields[index] !is json2.Null
}

// encode_binary emits one Chord message with no outer length. Only validated
// protocol fields reach the positional writers. Compressed parts remain opaque.
pub fn encode_binary(frame LinkFrame) ![]u8 {
	validate_frame(frame)!
	wrapped := frame.tuple[0].str() == '@'
	fields := if wrapped { frame.tuple[2].as_array() } else { frame.tuple }
	tag := fields[0].str()
	kind := binary_tags.index(tag)
	if kind < 0 {
		return error('Unknown binary link kind')
	}
	trace_at := if tag == 'H' { 11 } else { 6 }
	traced := tag in ['H', 'c'] && binary_present(fields, trace_at)
	old := (tag == 'c' && binary_present(fields, 7)) || (tag == 'a' && fields.len > 1)
	mut header := u8(kind)
	if wrapped {
		header |= binary_origin
	}
	if traced {
		header |= binary_trace
	}
	if old {
		header |= binary_old
	}
	mut w := BinaryWriter{}
	w.byte(header)!
	if wrapped {
		w.varint(frame.tuple[1].i64())!
	}
	if traced {
		w.json(fields[trace_at])!
	}
	match tag {
		'h' {
			w.varint(fields[1].i64())!
			w.uuid(fields[2].str())!
			w.varint(if fields.len > 3 { fields[3].i64() } else { i64(0) })!
		}
		'H' {
			w.hold(fields)!
		}
		'F' {
			w.varint(fields[1].i64())!
			w.indexes(fields[2].as_array())!
			w.varint(fields[3].i64())!
		}
		'R', 'l', 'T', 'x', 'a' {
			for value in fields[1..] {
				w.varint(value.i64())!
			}
		}
		'c', 'r' {
			start := if tag == 'c' { 4 } else { 2 }
			for value in fields[1..start] {
				w.varint(value.i64())!
			}
			w.payload(fields, start, frame.segments)!
		}
		'b', 's' {
			w.holds(fields[1].as_array(), tag == 'b')!
		}
		'f' {
			w.varint(fields[1].i64())!
			cause := binary_causes.index(fields[2].str())
			if cause < 0 {
				return error('Invalid binary link cause')
			}
			w.byte(u8(cause))!
			w.json(fields[3])!
			// A non-zero value is one plus the backoff in milliseconds.
			w.varint(if fields.len > 4 { fields[4].i64() + 1 } else { i64(0) })!
		}
		'e', 'g' {
			w.varint(fields[1].i64())!
			w.json(fields[2])!
		}
		'V' {
			w.json(fields[1])!
		}
		'E' {
			events := fields[1].as_array()
			w.count(events.len)!
			for item in events {
				event := item.as_array()
				for value in event[..3] {
					w.varint(value.i64())!
				}
				w.part(event[3])!
			}
		}
		'C', 'p', 'P' {}
		else {
			return error('Unknown binary link kind')
		}
	}
	return w.data
}

// decode_binary consumes one whole frame. JSON parts become the equivalent
// text-codec values, deflated parts become base64 and segments remain raw.
pub fn decode_binary(data []u8) !LinkFrame {
	if data.len == 0 || data.len > max_link_bytes {
		return error('Invalid binary link size')
	}
	mut r := BinaryReader{ data: data }
	header := r.byte()!
	kind := int(header & 0x1f)
	if kind >= binary_tags.len {
		return error('Unknown binary link kind')
	}
	tag := binary_tags[kind]
	wrapped := header & binary_origin != 0
	traced := header & binary_trace != 0
	old := header & binary_old != 0
	if (traced && tag !in ['H', 'c']) || (old && tag !in ['c', 'a'])
		|| !contracts.link_origin(tag, wrapped) {
		return error('Invalid binary link header')
	}
	origin := if wrapped { r.varint()! } else { i64(0) }
	trace := if traced { r.json()! } else { json2.Any(json2.null) }
	if traced && trace is json2.Null {
		return error('Invalid binary link trace')
	}
	mut fields := [json2.Any(tag)]
	match tag {
		'h' {
			fields << json2.Any(r.varint()!)
			fields << json2.Any(r.uuid()!)
			calls := r.varint()!
			if calls > 0 {
				fields << json2.Any(calls)
			}
		}
		'H' {
			r.hold(mut fields, trace)!
		}
		'F' {
			fields << json2.Any(r.varint()!)
			fields << json2.Any(r.indexes()!)
			fields << json2.Any(r.varint()!)
		}
		'R', 'l', 'x' {
			fields << json2.Any(r.varint()!)
		}
		'T' {
			fields << json2.Any(r.varint()!)
			fields << json2.Any(r.varint()!)
		}
		'a' {
			if old {
				fields << json2.Any(r.varint()!)
			}
		}
		'c', 'r' {
			fields << json2.Any(r.varint()!)
			if tag == 'c' {
				fields << json2.Any(r.varint()!)
				fields << json2.Any(r.varint()!)
			}
			r.payload(mut fields)!
			if traced {
				binary_optional(mut fields, 6, trace)
			}
			if old {
				binary_optional(mut fields, 7, json2.Any(true))
			}
		}
		'b', 's' {
			fields << json2.Any(r.holds(tag == 'b')!)
		}
		'f' {
			fields << json2.Any(r.varint()!)
			cause := int(r.byte()!)
			if cause >= binary_causes.len {
				return error('Invalid binary link cause')
			}
			fields << json2.Any(binary_causes[cause])
			fields << r.json()!
			delay := r.varint()!
			if delay != 0 {
				fields << json2.Any(delay - 1)
			}
		}
		'e', 'g' {
			fields << json2.Any(r.varint()!)
			fields << r.json()!
		}
		'V' {
			fields << r.json()!
		}
		'E' {
			count := r.count(4)!
			mut events := []json2.Any{cap: count}
			for _ in 0 .. count {
				mut event := []json2.Any{cap: 4}
				for _ in 0 .. 3 {
					event << json2.Any(r.varint()!)
				}
				event << r.part()!
				events << json2.Any(event)
			}
			fields << json2.Any(events)
		}
		'C', 'p', 'P' {}
		else {
			return error('Unknown binary link kind')
		}
	}
	if r.at != data.len {
		return error('Trailing binary link bytes')
	}
	frame := LinkFrame{
		tuple:    if wrapped {
			[json2.Any('@'), json2.Any(origin), json2.Any(fields)]
		} else {
			fields
		}
		segments: r.segments
	}
	validate_frame(frame)!
	return frame
}
