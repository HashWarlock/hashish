module telemetry

// Pi packages/chord/src/telemetry-ingest/recorder.ts (MIT, docs/vroom/PI-LICENSE).
// A single owner supplies wall times in milliseconds and serializes calls.
// Only settled spans enter this queue. Nothing here opens a store or transport.
import hashish.internal.model { field, render, sorted_keys }
import json2
import math

pub const ingest_interval_ms = 10000

@[heap; noinit]
pub struct IngestRecorder {
	capacity int
mut:
	spans                []json2.Any
	measurements         map[string]json2.Any
	in_flight            int
	in_flight_metrics    int
	dropped_spans        u64
	dropped_measurements u64
	stopped              bool
	scope                string
	sequence             i64
}

pub struct IngestRecorderStats {
pub:
	queued_spans         int
	queued_measurements  int
	in_flight            int
	in_flight_metrics    int
	dropped_spans        u64
	dropped_measurements u64
	stopped              bool
}

pub fn ingest_recorder(capacity int) !&IngestRecorder {
	if capacity < 0 { return error('Invalid telemetry capacity') }
	return &IngestRecorder{ capacity: capacity }
}

pub fn (r &IngestRecorder) stats() IngestRecorderStats {
	return IngestRecorderStats{
		queued_spans:         r.spans.len
		queued_measurements:  r.measurements.len
		in_flight:            r.in_flight
		in_flight_metrics:    r.in_flight_metrics
		dropped_spans:        r.dropped_spans
		dropped_measurements: r.dropped_measurements
		stopped:              r.stopped
	}
}

// No queued value can be changed through an input array or nested object.
fn ingest_copy(value json2.Any) json2.Any {
	match value {
		map[string]json2.Any {
			mut out := map[string]json2.Any{}
			for k, v in value { out[k] = ingest_copy(v) }
			return out
		}
		[]json2.Any { return value.map(ingest_copy(it)) }
		else { return value }
	}
}

fn (mut r IngestRecorder) enqueue_span(span json2.Any) int {
	if r.stopped { return 0 }
	if r.spans.len >= r.capacity - r.in_flight {
		r.dropped_spans++
		return 0
	}
	r.spans << ingest_copy(span)
	return 1
}

// Internal equality key only. Pi groups by interval, instrument, unit and
// attributes. Use binary64 values so 1 and 1.0 coincide without a lossy
// decimal conversion, and normalize both signs of zero like JSON.stringify.
fn ingest_series(metric map[string]json2.Any) string {
	mut attrs := map[string]json2.Any{}
	for k, v in field(metric, 'attributes').as_map() {
		if v is string || v is bool {
			attrs[k] = v
		} else {
			f := v.f64()
			attrs[k] = if f == 0 { u64(0) } else { math.f64_bits(f) }
		}
	}
	return render(json2.Any([json2.Any(field(metric, 'intervalMs').i64()), field(metric, 'name'),
		field(metric, 'kind'), field(metric, 'unit'), json2.Any(attrs)]), .canonical)
}

// An existing interval may still grow at capacity. Each rejected row costs
// one dropped measurement, independent of its aggregate count.
fn (mut r IngestRecorder) merge_measurement(raw json2.Any) {
	row := raw.as_map()
	// Chord's shape admits integers outside the exact range of a JS Number.
	// Refuse them before converting to i64 or combining counts.
	if field(row, 'intervalMs').f64() > 9007199254740991.0
		|| field(row, 'count').f64() > 9007199254740991.0 {
		r.dropped_measurements++
		return
	}
	key := ingest_series(row)
	if prior := r.measurements[key] {
		old := prior.as_map()
		count := field(row, 'count').i64()
		previous := field(old, 'count').i64()
		sum := field(old, 'sum').f64() + field(row, 'sum').f64()
		if count > 9007199254740991 - previous || math.is_inf(sum, 0) {
			r.dropped_measurements++
			return
		}
		mut merged := ingest_copy(raw).as_map()
		merged['count'] = count + previous
		merged['sum'] = sum
		merged['min'] = math.min(field(old, 'min').f64(), field(row, 'min').f64())
		merged['max'] = math.max(field(old, 'max').f64(), field(row, 'max').f64())
		r.measurements[key] = merged
	} else if r.measurements.len >= r.capacity - r.in_flight_metrics {
		r.dropped_measurements++
	} else {
		r.measurements[key] = ingest_copy(raw)
	}
}

// Direct ingest accepts already authorized internal batches. Validate the
// entire batch before touching either lane. External callers use the facet.
pub fn (mut r IngestRecorder) ingest(batch json2.Any) !int {
	if r.stopped { return 0 }
	validate_worker_batch(batch)!
	data := batch.as_map()
	mut queued := 0
	for span in field(data, 'spans').as_array() { queued += r.enqueue_span(span) }
	for row in field(data, 'metrics').as_array() { r.merge_measurement(row) }
	return queued
}

fn ingest_interval(now_ms i64) i64 {
	return now_ms - now_ms % ingest_interval_ms
}

// Local samples use ten-second buckets. An incoming aggregate retains its
// own interval, even if that interval is ahead of the local wall clock.
pub fn (mut r IngestRecorder) measure(now_ms i64, kind string, name string, value f64,
	attributes map[string]json2.Any, unit ?string) ! {
	if r.stopped { return }
	if now_ms < 0 { return error('Invalid telemetry time') }
	mut row := {
		'intervalMs': json2.Any(ingest_interval(now_ms))
		'kind':       kind
		'name':       name
		'attributes': attributes
		'count':      1
		'sum':        value
		'min':        value
		'max':        value
	}
	if unit != none { row['unit'] = unit }
	validate_worker_batch(json2.Any({
		'spans':   json2.Any([]json2.Any{})
		'metrics': [json2.Any(row)]
	}))!
	mut ordered := map[string]json2.Any{}
	for key in sorted_keys(attributes.keys()) { ordered[key] = field(attributes, key) }
	row['attributes'] = ordered
	r.merge_measurement(row)
}

pub fn (r &IngestRecorder) pending(now_ms i64, partial bool) bool {
	if r.spans.len > 0 { return true }
	current := ingest_interval(now_ms)
	for _, raw in r.measurements {
		if partial || field(raw.as_map(), 'intervalMs').i64() < current { return true }
	}
	return false
}

@[params]
pub struct IngestTakeOptions {
pub:
	limit int = max_int
}

// The limit applies to spans only. As in Pi, the last taken batch counts
// against capacity. Owners must finish or abandon it before taking another.
pub fn (mut r IngestRecorder) take(now_ms i64, partial bool, options IngestTakeOptions) !json2.Any {
	if now_ms < 0 || options.limit < 0 { return error('Invalid telemetry batch request') }
	n := if options.limit < r.spans.len { options.limit } else { r.spans.len }
	spans := r.spans[..n].clone()
	r.spans = r.spans[n..].clone()
	r.in_flight = n
	current := ingest_interval(now_ms)
	mut rows := []json2.Any{}
	for key in r.measurements.keys() {
		row := r.measurements[key] or { continue }
		if !partial && field(row.as_map(), 'intervalMs').i64() >= current { continue }
		rows << row
		r.measurements.delete(key)
	}
	r.in_flight_metrics = rows.len
	return { 'spans': json2.Any(spans), 'metrics': rows }
}

pub fn (mut r IngestRecorder) release() {
	r.in_flight = 0
	r.in_flight_metrics = 0
}

pub fn (mut r IngestRecorder) stop(discard bool) {
	r.stopped = true
	if discard {
		r.spans = []
		r.measurements.clear()
	}
}
