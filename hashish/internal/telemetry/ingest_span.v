module telemetry

// Chord telemetry-ingest/recorder.ts and pi-telemetry memory.ts
// (MIT, docs/vroom/PI-LICENSE). Local spans belong to one recorder. A
// propagated identity can link spans across recorders but grants no access.
import hashish.internal.model { field }
import json2
import math

pub struct IngestContext {
	known    bool
	id       string
	trace_id string
}

// Internal trace root used by trusted process-to-process callers.
pub fn root_carrier(id string) json2.Any {
	return IngestContext{true, id, id}.inject()
}

pub fn ingest_extract(carrier json2.Any) IngestContext {
	if carrier !is map[string]json2.Any { return IngestContext{} }
	id := field(carrier, 'pi-sqlite-span')
	trace := field(carrier, 'pi-sqlite-trace')
	if id !is string { return IngestContext{} }
	if trace !is string { return IngestContext{} }
	return IngestContext{true, id, trace}
}

// JSON null represents the root or an inert span without a carrier.
pub fn (context IngestContext) inject() json2.Any {
	if !context.known { return json2.Any(json2.null) }
	return { 'pi-sqlite-span': json2.Any(context.id), 'pi-sqlite-trace': context.trace_id }
}

pub struct IngestClock {
mut:
	anchor f64
}

fn ingest_timestamp(value f64) bool {
	return value >= 0 && value <= 9007199254740991.0
}

fn ingest_round(ms f64) f64 {
	return math.round(ms * 1000) / 1000
}

pub fn ingest_clock(time_origin_ms f64) !IngestClock {
	if !ingest_timestamp(time_origin_ms) { return error('Invalid telemetry time origin') }
	return IngestClock{ anchor: time_origin_ms }
}

// Use one anchor across recorders. A wall-clock step larger than 10 ms
// reanchors subsequent starts without changing any open span's duration.
pub fn (mut clock IngestClock) now(wall_ms i64, monotonic_ms f64) !f64 {
	if wall_ms < 0 || wall_ms > 9007199254740991 || !ingest_timestamp(monotonic_ms) {
		return error('Invalid telemetry clock')
	}
	if math.abs(clock.anchor + monotonic_ms - f64(wall_ms)) > 10 {
		clock.anchor = f64(wall_ms) - monotonic_ms
	}
	return ingest_round(clock.anchor + monotonic_ms)
}

pub struct IngestSpanLink {
pub:
	context    IngestContext
	attributes map[string]json2.Any
}

@[params]
pub struct IngestSpanOptions {
pub:
	parent     IngestContext
	attributes map[string]json2.Any
	links      []IngestSpanLink
}

@[noinit]
pub struct IngestSpan {
	name       string
	started_ms f64
	clock_ms   f64
	parent     IngestContext
pub:
	context IngestContext
mut:
	owner      &IngestRecorder
	attributes map[string]json2.Any
	events     []json2.Any
	links      []json2.Any
	status     map[string]json2.Any
	budget     IngestBudget
	settled    bool
}

// Supply the scope at creation of the first active span. Later changes do
// not alter the prefix. Timestamps come from the host's paired clocks.
pub fn (mut r IngestRecorder) start_span(scope string, name string, started_ms f64, clock_ms f64,
	options IngestSpanOptions) !&IngestSpan {
	if r.stopped { return &IngestSpan{ owner: r } }
	prefix := if r.sequence == 0 { scope } else { r.scope }
	if !ingest_id(prefix, 239) || !ingest_text(name, 1, 1024) || r.sequence >= 9007199254740991
		|| !ingest_timestamp(started_ms) || !ingest_timestamp(clock_ms)
		|| (options.parent.known && (!ingest_id(options.parent.id, 256)
		|| !ingest_id(options.parent.trace_id, 256))) {
		return error('Invalid local span')
	}
	id := prefix + ':' + (r.sequence + 1).str()
	trace := if options.parent.known { options.parent.trace_id } else { id }
	mut span := &IngestSpan{
		owner:      r
		name:       name
		started_ms: ingest_round(started_ms)
		clock_ms:   clock_ms
		parent:     options.parent
		context:    IngestContext{true, id, trace}
	}
	span.set_attributes(options.attributes)!
	for link in options.links { span.add_link(link)! }
	r.scope = prefix
	r.sequence++
	return span
}

fn (span &IngestSpan) active() bool {
	return span.context.known && !span.settled && !span.owner.stopped
}

pub fn (mut span IngestSpan) child(name string, started_ms f64, clock_ms f64,
	options IngestSpanOptions) !&IngestSpan {
	if !span.active() { return &IngestSpan{ owner: span.owner } }
	return span.owner.start_span('', name, started_ms, clock_ms, IngestSpanOptions{
		...options
		parent: span.context
	})!
}

pub fn (mut span IngestSpan) set_attributes(attrs map[string]json2.Any) ! {
	if !span.active() { return }
	mut budget := span.budget
	if !budget.accepts(attrs, 0) || !ingest_attributes(attrs, .worker) {
		return error('Invalid local span attributes')
	}
	mut merged := span.attributes.clone()
	for key, value in attrs { merged[key] = ingest_copy(value) }
	if merged.len > 256 { return error('Too many local span attributes') }
	span.attributes = merged
	span.budget = budget
}

pub fn (mut span IngestSpan) add_link(link IngestSpanLink) ! {
	if !span.active() || !link.context.known { return }
	mut budget := span.budget
	if span.links.len >= 256 || !ingest_id(link.context.id, 256) || !ingest_id(link.context.trace_id, 256)
		|| !budget.accepts(link.attributes, 0) || !ingest_attributes(link.attributes, .worker) {
		return error('Invalid local span link')
	}
	span.links << json2.Any({
		'spanId':     json2.Any(link.context.id)
		'traceId':    link.context.trace_id
		'attributes': ingest_copy(link.attributes)
	})
	span.budget = budget
}

pub fn (mut span IngestSpan) add_event(clock_ms f64, name string, attrs map[string]json2.Any) ! {
	if !span.active() { return }
	mut budget := span.budget
	if span.events.len >= 1024 || !ingest_timestamp(clock_ms) || clock_ms < span.clock_ms
		|| !ingest_text(name, 1, 1024) || !budget.take(name) || !budget.accepts(attrs, 0)
		|| !ingest_attributes(attrs, .worker) {
		return error('Invalid local span event')
	}
	span.events << json2.Any({
		'name':       json2.Any(name)
		'timeMs':     ingest_round(clock_ms - span.clock_ms)
		'attributes': ingest_copy(attrs)
	})
	span.budget = budget
}

pub fn (mut span IngestSpan) set_status(status map[string]json2.Any) ! {
	if !span.active() { return }
	if !ingest_status(status) { return error('Invalid local span status') }
	span.status = ingest_copy(status).as_map()
}

// An empty failure map represents an exception without diagnostic details.
// Only explicit, pre-redacted fields are accepted. No V error is serialized.
pub fn (mut span IngestSpan) finish(clock_ms f64, failure ?map[string]json2.Any) !bool {
	if !span.active() { return false }
	if !ingest_timestamp(clock_ms) || clock_ms < span.clock_ms { return error('Invalid span end') }
	mut status := span.status.clone()
	if status.len == 0 {
		status['status'] = 'ok'
		if failure != none {
			status['status'] = 'error'
			if failure.len > 0 { status['error'] = failure }
		}
	}
	mut row := {
		'id':         json2.Any(span.context.id)
		'traceId':    span.context.trace_id
		'name':       span.name
		'startedMs':  span.started_ms
		'endedMs':    ingest_round(span.started_ms + clock_ms - span.clock_ms)
		'attributes': span.attributes
		'links':      span.links
		'events':     span.events
		'status':     status
	}
	if span.parent.known { row['parentId'] = span.parent.id }
	validate_worker_batch(json2.Any({
		'spans':   json2.Any([json2.Any(row)])
		'metrics': []json2.Any{}
	}))!
	span.settled = true
	return span.owner.enqueue_span(row) == 1
}
