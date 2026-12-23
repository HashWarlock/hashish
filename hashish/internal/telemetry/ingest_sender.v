module telemetry

// Chord telemetry-ingest/sender.ts (MIT, docs/vroom/PI-LICENSE). A single
// host owns a recorder and its sender. Only the host can supply a trusted
// binding, deliver an effect or settle a call. This module has no transport.
import hashish.internal.model { field }
import json2

pub enum IngestDestination {
	page
	worker
}

pub enum SendKind {
	idle
	busy
	empty
	requeued
	rejected
	deliver
	release
}

pub struct IngestDispatch {
pub:
	kind   SendKind
	ticket u64
	batch  json2.Any = json2.null
}

pub struct IngestSenderStats {
pub:
	waiting         int
	sending         bool
	stopped         bool
	delivered       u64
	refused         u64
	requeued        u64
	rejected        u64
	omitted_metrics u64
}

// Bound pending send requests independently of the recorder's two queues.
pub const ingest_send_limit = 1024

@[heap; noinit]
pub struct IngestSender {
	destination IngestDestination
mut:
	recorder        &IngestRecorder
	requests        [ingest_send_limit]bool
	head            int
	waiting         int
	stopped         bool
	sequence        u64
	active          u64
	delivered       u64
	refused         u64
	requeued        u64
	rejected        u64
	omitted_metrics u64
}

pub fn (mut r IngestRecorder) sender(destination IngestDestination) !&IngestSender {
	if r.in_flight != 0 || r.in_flight_metrics != 0 {
		return error('Telemetry recorder already sending')
	}
	return &IngestSender{ destination: destination, recorder: r }
}

pub fn (s &IngestSender) stats() IngestSenderStats {
	return IngestSenderStats{
		waiting:         s.waiting
		sending:         s.active != 0
		stopped:         s.stopped
		delivered:       s.delivered
		refused:         s.refused
		requeued:        s.requeued
		rejected:        s.rejected
		omitted_metrics: s.omitted_metrics
	}
}

// Like Pi's promise chain, remember the partial flag now and inspect the
// recorder and the held object only when this request reaches the front.
pub fn (mut s IngestSender) send(partial bool) !bool {
	if s.stopped { return false }
	if s.waiting == ingest_send_limit { return error('Too many pending telemetry sends') }
	s.requests[(s.head + s.waiting) % ingest_send_limit] = partial
	s.waiting++
	return true
}

// Before binding, rotate the complete take to the back. It can contain more
// than one wire batch of metrics. Reuse trusted recorder rows only here.
fn (mut r IngestRecorder) requeue_take(spans []json2.Any, rows []json2.Any) {
	r.release()
	if r.stopped { return }
	for span in spans { r.enqueue_span(span) }
	for row in rows { r.merge_measurement(row) }
}

// A page has nothing to send without a span. It takes eligible metrics along
// with the spans but never emits them. Worker metrics use a separate row cap.
// live_authorized means the correct held object and ingest grant are live.
pub fn (mut s IngestSender) dispatch(now_ms i64, live_authorized bool) !IngestDispatch {
	if s.active != 0 { return IngestDispatch{ kind: .busy } }
	if s.waiting == 0 { return IngestDispatch{ kind: .idle } }
	if now_ms < 0 || now_ms > 9007199254740991 { return error('Invalid telemetry clock') }
	if s.recorder.in_flight != 0 || s.recorder.in_flight_metrics != 0 {
		return error('Telemetry recorder already sending')
	}
	if s.sequence == max_u64 { return error('Telemetry ticket limit') }
	partial := s.requests[s.head]
	s.head = (s.head + 1) % ingest_send_limit
	s.waiting--
	page := s.destination == .page
	if (page && s.recorder.spans.len == 0) || (!page && !s.recorder.pending(now_ms, partial)) {
		return IngestDispatch{ kind: .empty }
	}
	limit := if page { page_batch_spans } else { worker_batch_rows }
	data := s.recorder.take(now_ms, partial, limit: limit)!.as_map()
	spans := field(data, 'spans').as_array()
	rows := field(data, 'metrics').as_array()
	if !live_authorized {
		s.recorder.requeue_take(spans, rows)
		s.requeued++
		return IngestDispatch{ kind: .requeued }
	}
	mut outbound := {
		'spans': json2.Any(spans)
	}
	n := if page {
		0
	} else if rows.len > worker_batch_rows {
		worker_batch_rows
	} else {
		rows.len
	}
	s.omitted_metrics += u64(rows.len - n)
	if !page { outbound['metrics'] = rows[..n].clone() }
	payload := json2.Any(outbound)
	// A worker-shaped input may violate the stricter page contract. Deny
	// the entire send locally and free capacity as for a refused batch.
	if !ingest_batch_shape(payload, if page { IngestSource.page } else { IngestSource.worker }) {
		s.recorder.release()
		s.rejected++
		return IngestDispatch{ kind: .rejected }
	}
	s.sequence++
	s.active = s.sequence
	return IngestDispatch{ kind: .deliver, ticket: s.active, batch: payload }
}

// A refused or lost call is terminal for this batch. A successful call may
// still have dropped rows at the remote store. Neither outcome requeues.
pub fn (mut s IngestSender) settle(ticket u64, delivered bool) ! {
	if ticket == 0 || ticket != s.active { return error('Unexpected telemetry completion') }
	s.active = 0
	s.recorder.release()
	if delivered { s.delivered++ } else { s.refused++ }
}

// The host releases its held object on each stop. Existing requests retain
// their order and observe the binding at dispatch. The recorder stays open.
pub fn (mut s IngestSender) stop() IngestDispatch {
	s.stopped = true
	return IngestDispatch{ kind: .release }
}
