module telemetry

// Shape checks for Pi Chord telemetry-ingest/batch.ts (docs/vroom/PI-LICENSE).
// The caller supplies decoded JSON. A valid shape carries no authority and
// says nothing about whether text or attributes are safe to disclose.
import encoding.utf8
import hashish.internal.model { field, str_field }
import json2
import math

pub const page_batch_spans = 100
pub const worker_batch_rows = 1000

// V-side resource limits. A shared value counts once per occurrence. The
// deepest valid leaf is an item of a worker event or link attribute vector.
const ingest_text_bytes = 4 * 1024 * 1024
const ingest_values = 250000
const ingest_vector_items = 65536

struct IngestBudget {
mut:
	bytes  int = ingest_text_bytes
	values int = ingest_values
}

fn (mut b IngestBudget) take(text string) bool {
	if text.len > b.bytes || !utf8.validate_str(text) { return false }
	b.bytes -= text.len
	return true
}

fn (mut b IngestBudget) accepts(raw json2.Any, depth int) bool {
	if depth > 7 || b.values <= 0 { return false }
	b.values--
	match raw {
		string { return b.take(raw) }
		[]json2.Any {
			if raw.len > ingest_vector_items || raw.len > b.values { return false }
			for item in raw {
				if !b.accepts(item, depth + 1) { return false }
			}
		}
		map[string]json2.Any {
			if raw.len > 256 || raw.len > b.values { return false }
			for key, value in raw {
				if !b.take(key) || !b.accepts(value, depth + 1) { return false }
			}
		}
		else {}
	}
	return true
}

// Every required field is checked by name below. Counting only the optional
// keys actually present rejects extras even when optional fields are absent.
fn ingest_object(raw json2.Any, required int, optional string) bool {
	if raw !is map[string]json2.Any { return false }
	return raw.len == required + int(optional in raw)
}

fn ingest_number(raw json2.Any) bool {
	return match raw {
		i8, i16, i32, int, i64, u8, u16, u32, u64 { true }
		f32, f64 { !math.is_nan(raw.f64()) && !math.is_inf(raw.f64(), 0) }
		else { false }
	}
}

fn ingest_int(raw json2.Any) bool {
	return ingest_number(raw) && math.trunc(raw.f64()) == raw.f64()
}

fn ingest_time(raw json2.Any) bool {
	return ingest_number(raw) && raw.f64() >= 0
}

fn ingest_id(raw json2.Any, limit int) bool {
	if raw !is string { return false }
	if raw.len < 1 || raw.len > limit { return false }
	for ch in raw {
		if ch < 0x21 || ch > 0x7e { return false }
	}
	return true
}

// Pi counts Unicode code points and refuses C0, DEL and C1 controls.
fn ingest_text(raw json2.Any, min int, max int) bool {
	if raw !is string { return false }
	if raw.len < min || raw.len > 4 * max { return false }
	mut pos := 0
	mut count := 0
	for pos < raw.len {
		ch, size := utf8.decode_rune_at(raw, pos)
		// The host can also supply text outside a batch. A real U+FFFD
		// takes three bytes, an invalid sequence consumes one.
		if size == 0 || (size == 1 && ch == 0xfffd) || ch < 0x20 || (ch >= 0x7f && ch <= 0x9f) {
			return false
		}
		count++
		if count > max { return false }
		pos += size
	}
	return count >= min
}

enum IngestSource {
	page
	worker
	metric
}

fn ingest_attr(value json2.Any, source IngestSource) bool {
	match value {
		string {
			return match source {
				.page { ingest_text(value, 0, 256) }
				.worker { utf8.len(value) <= 65536 }
				.metric { utf8.len(value) <= 4096 }
			}
		}
		bool { return true }
		[]json2.Any {
			if source != .worker { return false }
			for item in value {
				if item !is string && !ingest_number(item) { return false }
			}
			return true
		}
		else { return ingest_number(value) }
	}
}

fn ingest_attributes(raw json2.Any, source IngestSource) bool {
	limit := match source {
		.page { 32 }
		.worker { 256 }
		.metric { 64 }
	}
	if raw !is map[string]json2.Any { return false }
	if raw.len > limit { return false }
	for key, value in raw {
		if !ingest_text(key, 1, 64) || !ingest_attr(value, source) { return false }
	}
	return true
}

fn ingest_status(raw json2.Any) bool {
	if raw !is map[string]json2.Any { return false }
	match str_field(raw, 'status') {
		'ok' { return raw.len == 1 }
		'error' {
			if 'error' !in raw { return raw.len == 1 }
			failure := field(raw, 'error')
			if failure !is map[string]json2.Any { return false }
			return raw.len == 2 && failure.len == 2
				&& ingest_text(field(failure, 'name'), 0, 64)
				&& ingest_text(field(failure, 'message'), 0, 500)
		}
		else { return false }
	}
}

fn ingest_span(raw json2.Any, source IngestSource) bool {
	if !ingest_object(raw, 9, 'parentId') { return false }
	span := raw.as_map()
	page := source == .page
	id_limit := if page { 128 } else { 256 }
	name_limit := if page { 128 } else { 1024 }
	if !ingest_id(field(span, 'id'), id_limit) || !ingest_id(field(span, 'traceId'), id_limit)
		|| ('parentId' in span && !ingest_id(field(span, 'parentId'), id_limit))
		|| !ingest_text(field(span, 'name'), 1, name_limit)
		|| !ingest_time(field(span, 'startedMs')) || !ingest_time(field(span, 'endedMs'))
		|| !ingest_attributes(field(span, 'attributes'), source) || !ingest_status(field(span, 'status')) {
		return false
	}
	events := field(span, 'events')
	links := field(span, 'links')
	event_limit := if page { 16 } else { 1024 }
	link_limit := if page { 8 } else { 256 }
	if events !is []json2.Any { return false }
	if links !is []json2.Any { return false }
	if events.len > event_limit || links.len > link_limit {
		return false
	}
	for event in events {
		if event !is map[string]json2.Any { return false }
		if event.len != 3
			|| !ingest_text(field(event, 'name'), 1, name_limit) || !ingest_time(field(event, 'timeMs'))
			|| !ingest_attributes(field(event, 'attributes'), source) {
			return false
		}
	}
	for link in links {
		if !ingest_object(link, 2, 'attributes') { return false }
		record := link.as_map()
		if !ingest_id(field(record, 'traceId'), id_limit) || !ingest_id(field(record, 'spanId'), id_limit)
			|| ('attributes' in record && !ingest_attributes(field(record, 'attributes'), source)) {
			return false
		}
	}
	return true
}

fn ingest_metric(raw json2.Any) bool {
	if !ingest_object(raw, 8, 'unit') { return false }
	m := raw.as_map()
	interval := field(m, 'intervalMs')
	count := field(m, 'count')
	return ingest_int(interval) && interval.f64() >= 0 && ingest_int(count) && count.f64() >= 0
		&& ingest_text(field(m, 'name'), 1, 256)
		&& str_field(m, 'kind') in ['counter', 'upDownCounter', 'histogram']
		&& ('unit' !in m || ingest_text(field(m, 'unit'), 0, 64))
		&& ingest_attributes(field(m, 'attributes'), .metric)
		&& ingest_number(field(m, 'sum')) && ingest_number(field(m, 'min'))
		&& ingest_number(field(m, 'max'))
}

fn ingest_batch_shape(raw json2.Any, source IngestSource) bool {
	if raw !is map[string]json2.Any { return false }
	page := source == .page
	limit := if page { page_batch_spans } else { worker_batch_rows }
	columns := if page { 1 } else { 2 }
	spans := field(raw, 'spans')
	if spans !is []json2.Any { return false }
	if raw.len != columns || spans.len > limit { return false }
	series := field(raw, 'metrics')
	if !page {
		if series !is []json2.Any { return false }
		if series.len > worker_batch_rows { return false }
	}
	mut budget := IngestBudget{}
	if !budget.accepts(raw, 0) { return false }
	for span in spans {
		if !ingest_span(span, source) { return false }
	}
	if !page {
		for metric in series.as_array() {
			if !ingest_metric(metric) { return false }
		}
	}
	return true
}

pub fn validate_page_batch(raw json2.Any) ! {
	if !ingest_batch_shape(raw, .page) { return error('Invalid page telemetry batch') }
}

pub fn validate_worker_batch(raw json2.Any) ! {
	if !ingest_batch_shape(raw, .worker) { return error('Invalid worker telemetry batch') }
}

// The upstream receipt has two signed integer fields, without minima.
pub fn validate_ingest_receipt(raw json2.Any) ! {
	if raw !is map[string]json2.Any { return error('Invalid telemetry receipt') }
	if raw.len != 2 || !ingest_int(field(raw, 'written'))
		|| !ingest_int(field(raw, 'dropped')) {
		return error('Invalid telemetry receipt')
	}
}
