module telemetry

// Decisions from Pi packages/chord/src/telemetry-ingest/facet.ts (MIT,
// docs/vroom/PI-LICENSE). Admission, identity and clocks belong to the host.
// No value in the submitted batch establishes any of them.
import hashish.internal.model { field, str_field }
import json2

pub const page_spans_per_minute = 1200
const ingest_budget_pages = 1000
const ingest_minute_ms = 60000

pub struct IngestReceipt {
pub:
	written int
	dropped int
}

struct IngestPageMinute {
	start i64
mut:
	spans int
}

// One admitted principal per instance. Entries expire a minute after their
// first request. Reading an existing entry does not refresh eviction order.
pub struct IngestPageBudgets {
mut:
	pages map[string]IngestPageMinute
}

fn (mut budgets IngestPageBudgets) minute(page string, now_ms i64) IngestPageMinute {
	if current := budgets.pages[page] {
		if now_ms - current.start < ingest_minute_ms { return current }
		budgets.pages.delete(page)
	}
	if budgets.pages.len >= ingest_budget_pages { budgets.pages.delete(budgets.pages.keys()[0]) }
	return IngestPageMinute{ start: now_ms }
}

pub fn (mut r IngestRecorder) ingest_page(mut budgets IngestPageBudgets, now_ms i64,
	incarnation string, admitted bool, principal_attrs map[string]json2.Any, batch json2.Any) !IngestReceipt {
	if !admitted || now_ms < 0 || !ingest_id(incarnation, 128) {
		return error('Page telemetry unavailable')
	}
	validate_page_batch(batch)!
	mut bounds := IngestBudget{}
	if !bounds.accepts(principal_attrs, 0) || !ingest_attributes(principal_attrs, .worker) {
		return error('Invalid trusted telemetry attributes')
	}
	prefix := 'browser:' + incarnation + ':'
	spans := field(batch.as_map(), 'spans').as_array()
	mut budget := budgets.minute(incarnation, now_ms)
	mut written := 0
	for raw in spans {
		if budget.spans >= page_spans_per_minute { break }
		span := raw.as_map()
		if !str_field(span, 'id').starts_with(prefix) || !str_field(span, 'traceId').starts_with(prefix)
			|| ('parentId' in span && !str_field(span, 'parentId').starts_with(prefix))
			|| field(span, 'endedMs').f64() < field(span, 'startedMs').f64() {
			continue
		}
		// An eligible span consumes budget even if the queue is full.
		budget.spans++
		mut attrs := { 'chord.host': json2.Any('browser') }
		for k, v in field(span, 'attributes').as_map() {
			if !k.starts_with('chord.') { attrs[k] = v }
		}
		for k, v in principal_attrs { attrs[k] = v }
		mut stamped := span.clone()
		stamped['attributes'] = attrs
		written += r.enqueue_span(stamped)
	}
	budgets.pages[incarnation] = budget
	return IngestReceipt{written, spans.len - written}
}

// The server resolves the granted worker's host address. An absent grant
// provides no address and cannot ingest. Only the host attribute is replaced.
pub fn (mut r IngestRecorder) ingest_worker(worker_host string, batch json2.Any) !IngestReceipt {
	if !ingest_text(worker_host, 1, 1024) { return error('Worker telemetry unavailable') }
	validate_worker_batch(batch)!
	data := batch.as_map()
	spans := field(data, 'spans').as_array()
	mut written := 0
	if !r.stopped {
		for raw in spans {
			mut stamped := raw.as_map().clone()
			mut attrs := field(stamped, 'attributes').as_map().clone()
			attrs['chord.host'] = worker_host
			stamped['attributes'] = attrs
			written += r.enqueue_span(stamped)
		}
		for row in field(data, 'metrics').as_array() { r.merge_measurement(row) }
	}
	return IngestReceipt{written, spans.len - written}
}
