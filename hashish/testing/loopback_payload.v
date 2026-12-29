module testing

import hashish.internal.chord
import hashish.internal.contracts
import json2

// A method declares whether its arguments and result can contain byte
// leaves. Even a call with no byte leaves then carries an empty table.
pub type Payload = chord.Payload

// An alias of a recursive sum type cannot wrap maps of the alias
// directly. Keep conversions at this API boundary.
pub fn payload_record(fields map[string]Payload) Payload {
	mut out := map[string]chord.Payload{}
	for k, v in fields { out[k] = v }
	return Payload(out)
}

pub fn payload_list(values []Payload) Payload {
	mut out := []chord.Payload{cap: values.len}
	for v in values { out << chord.Payload(v) }
	return Payload(out)
}

pub fn payload_fields(value Payload) !map[string]Payload {
	if value is map[string]chord.Payload {
		mut out := map[string]Payload{}
		for k, v in value { out[k] = Payload(v) }
		return out
	}
	return error(unavailable)
}

pub fn payload_items(value Payload) ![]Payload {
	if value is []chord.Payload { return value.map(Payload(it)) }
	return error(unavailable)
}

pub struct PayloadSchema {
pub:
	arguments bool
	result    bool
}

pub struct PayloadMethod {
pub:
	schema PayloadSchema
	invoke fn (Payload) !Payload @[required]
}

const fixture_wire_max = 1064960

fn (options ListenerOptions) frame_size() int {
	return if options.large_segments { fixture_wire_max } else { 16384 }
}

fn valid_payloads(binding ObjectBinding) bool {
	for method, entry in binding.payloads {
		if method !in binding.methods || (!entry.schema.arguments && !entry.schema.result) { return false }
	}
	return true
}

fn segment_total(segments [][]u8) !int {
	mut n := 0
	for bytes in segments {
		if !contracts.payload_fits(n, bytes.len, 1048576) { return error(unavailable) }
		n += bytes.len
	}
	return n
}

// Validate the wire length independently of the byte table. A large
// extension is only available to a call or result with actual segments.
fn site_frame(raw []u8, extended bool) !chord.LinkFrame {
	if raw.len > if extended { fixture_wire_max } else { 16384 } { return error(unavailable) }
	frame := chord.decode_binary(raw)!
	fields := frame.tuple
	marked := (fields[0].str() == 'c' && fields.len == 6) || (fields[0].str() == 'r' && fields.len == 4)
	if !contracts.fixture_payload_fits(extended, marked, raw.len, segment_total(frame.segments)!) {
		return error(unavailable)
	}
	return frame
}

fn payload_message(header []json2.Any, body chord.PayloadPart, extended bool) ![]u8 {
	n := segment_total(body.segments)!
	mut fields := header.clone()
	fields << site_part(body.value)
	if body.marked { fields << json2.Any(body.segments.map(json2.Any(it.len))) }
	raw := chord.encode_binary(chord.LinkFrame{fields, body.segments})!
	if !contracts.fixture_payload_fits(extended, body.marked, raw.len, n) { return error(unavailable) }
	return raw
}

fn decode_method(frame chord.LinkFrame, offset int, marked bool) !Payload {
	if frame.tuple.len != offset + 1 + int(marked) { return error(unavailable) }
	value := site_value(frame.tuple[offset])!
	return chord.PayloadPart{value, frame.segments, marked}.resolve()!
}

fn (obj ObjectBinding) execute(frame chord.LinkFrame, method int, extended bool) ![]u8 {
	fields := frame.tuple
	marked := fields.len == 6
	header := [json2.Any('r'), fields[1]]
	if entry := obj.payloads[method] {
		if contracts.fixture_payload_mode(true, true, marked, entry.schema.arguments, entry.schema.result) != 2 {
			return error(unavailable)
		}
		args := decode_method(frame, 4, entry.schema.arguments)!
		if !obj.live() { return error(unavailable) }
		result := entry.invoke(args)!
		return payload_message(header, chord.payload_part(result, entry.schema.result)!, extended)!
	}
	if contracts.fixture_payload_mode(true, false, marked, false, false) != 1 { return error(unavailable) }
	answer := obj.invoke(method, site_value(fields[4])!)!
	return site_message([json2.Any('r'), fields[1], site_part(answer)])!
}

// A push can revoke a grant between callback completion and the socket
// write. Never release a result from a binding retired by that push.
fn (o ObjectSession) release_reply() bool {
	if o.reply_for == 0 { return true }
	obj := o.handles[o.reply_for] or { return false }
	return obj.live() && o.active()
}

// Schema mismatches never retry or fall back to an ordinary JSON call.
pub fn (object ClientObject) call_payload(method int, args Payload, schema PayloadSchema) !Payload {
	if !schema.arguments && !schema.result { return error(unavailable) }
	part := chord.payload_part(args, schema.arguments) or { return error(unavailable) }
	frame := object.client.request_at(object.id, method, part)!
	return decode_method(frame, 2, schema.result) or { return error(unavailable) }
}
