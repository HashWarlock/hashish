module chord

import json2

struct ConnectionReference {
	revision string
	cases    []ConnectionTrace
}

struct ConnectionTrace {
	name  string
	steps []ConnectionStep
}

struct ConnectionStep {
	event   ConnectionEvent
	intents []ConnectionIntent
	status  ConnectionState
	stopped bool
	link    u64
	timer   u64
}

// Replay the actual calls made by keepConnected to the fake owner, down to
// timer deadlines, handles and callback order. No wall clock or I/O here.
fn test_connection_replays_pinned_keep_connected() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-connection.json').to_string()
	reference := json2.decode[ConnectionReference](raw, strict: true)!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert reference.cases.len == 32
	mut events := 0
	mut intents := 0
	for trace in reference.cases {
		mut c := ConnectionLoop{}
		for i, step in trace.steps {
			label := '${trace.name} step ${i} ${step.event.kind}'
			actual := c.advance(step.event)!
			assert actual == step.intents, label
			assert c.status() == step.status, label
			assert c.stopped() == step.stopped, label
			assert c.link == step.link && c.timer == step.timer, label
			events++
			intents += actual.len
		}
		assert c.stopped() && c.link == 0 && c.timer == 0 && c.question == 0, trace.name
	}
	assert events == 261 && intents == 633
}

fn test_connection_invalid_clock_or_control_id_leaves_state_intact() ! {
	mut c := ConnectionLoop{}
	c.advance(kind: .start, at_ms: 21)!
	before := c
	for event in [
		ConnectionEvent{ kind: .opened, at_ms: 20, id: 1 },
		ConnectionEvent{ kind: .received, at_ms: max_i64, id: 1 },
		ConnectionEvent{ kind: .wake, at_ms: 22, id: 1 },
		ConnectionEvent{ kind: .stop, at_ms: 22, id: 1 },
	] {
		if _ := c.advance(event) {
			assert false, 'Unexpected event ${event}'
		}
		assert c == before
	}
	assert c.advance(kind: .opened, at_ms: 21, id: 1)!.len == 2
	assert c.status() == .connected
}

fn test_connection_wrong_handle_or_early_delivery_cannot_consume_a_timer() ! {
	mut c := ConnectionLoop{}
	c.advance(kind: .start)!
	for kind in [ConnectionEventKind.opened, .received, .closed, .retry_denied] {
		assert c.advance(kind: kind, id: 2)!.len == 0
	}
	assert c.advance(kind: .timer, id: 2, at_ms: 19999)!.len == 0
	assert c.advance(kind: .timer, id: 1, at_ms: 20000)!.len == 0
	assert c.status() == .connecting && c.link == 1 && c.timer == 2
	assert c.advance(kind: .timer, id: 2, at_ms: 20000)! == [
		ConnectionIntent{ kind: .close, id: 1 },
		ConnectionIntent{ kind: .report, state: .waiting },
		ConnectionIntent{ kind: .schedule, id: 3, due_ms: 20250 },
		ConnectionIntent{ kind: .can_retry, id: 4 },
	]
	assert c.advance(kind: .closed, id: 1, at_ms: 20000)!.len == 0
	assert c.advance(kind: .retry_denied, id: 3, at_ms: 20000)!.len == 0
	assert c.advance(kind: .timer, id: 3, at_ms: 20250)!.len == 3
	assert c.status() == .connecting && c.link == 5 && c.question == 4
}

fn test_connection_start_is_single_use_and_stop_is_terminal() ! {
	mut c := ConnectionLoop{}
	assert c.status() == .idle && !c.stopped()
	assert c.advance(kind: .wake)!.len == 0
	assert c.advance(kind: .start)!.len == 4
	assert c.advance(kind: .start)!.len == 0
	assert c.advance(kind: .stop)! == [
		ConnectionIntent{ kind: .unwatch },
		ConnectionIntent{ kind: .close, id: 1 },
		ConnectionIntent{ kind: .cancel, id: 2 },
		ConnectionIntent{ kind: .report, state: .waiting },
	]
	assert c.status() == .waiting && c.stopped()
	for kind in [ConnectionEventKind.start, .stop, .wake, .timer, .opened, .closed, .retry_allowed] {
		assert c.advance(kind: kind, at_ms: 99999)!.len == 0
	}
	mut unused := ConnectionLoop{}
	assert unused.advance(kind: .stop)!.len == 0
	assert unused.advance(kind: .start)!.len == 0
	assert unused.stopped() && unused.status() == .idle
}

fn test_connection_many_failures_saturate_without_wrapping() ! {
	mut c := ConnectionLoop{}
	c.advance(kind: .start)!
	for i in 0 .. 2000 {
		link := c.link
		at_ms := c.now_ms
		closed := c.advance(kind: .closed, at_ms: at_ms, id: link)!
		if i >= 5 {
			assert closed[2].due_ms - at_ms == 5000
		}
		assert c.question == 4
		c.advance(kind: .timer, at_ms: c.due_ms, id: c.timer)!
		assert c.status() == .connecting && c.link > link
	}
	c.advance(kind: .retry_denied, at_ms: c.now_ms, id: 4)!
	assert c.stopped() && c.status() == .waiting
}

fn test_connection_wake_expires_once_and_only_a_current_denial_stops_retry() ! {
	for elapsed in [26000, 26001] {
		mut c := ConnectionLoop{}
		c.advance(kind: .start)!
		link := c.link
		c.advance(kind: .opened, id: link)!
		c.advance(kind: .wake, at_ms: 100)!
		assert c.due_ms == 25001
		timer := c.timer
		now := i64(100 + elapsed)
		c.advance(kind: .closed, id: link, at_ms: now, offline: true)!
		assert c.due_ms == if elapsed == 26000 { now } else { now + 5000 }
		assert c.backoff == 500 && c.woken_at == -1
		assert c.advance(kind: .timer, id: timer, at_ms: now)!.len == 0
		question := c.question
		c.advance(kind: .timer, id: c.timer, at_ms: c.due_ms)!
		c.advance(kind: .retry_allowed, id: question, at_ms: c.now_ms)!
		c.advance(kind: .closed, id: c.link, at_ms: c.now_ms)!
		assert c.due_ms == c.now_ms + 500 && c.question != question
		assert c.advance(kind: .retry_denied, id: question, at_ms: c.now_ms)!.len == 0
		assert !c.stopped()
		c.advance(kind: .retry_denied, id: c.question, at_ms: c.now_ms)!
		assert c.stopped() && c.timer == 0 && c.question == 0
	}
}

fn test_connection_frame_at_stale_boundary_and_clock_headroom() ! {
	for elapsed in [25000, 25001] {
		mut c := ConnectionLoop{}
		c.advance(kind: .start)!
		c.advance(kind: .opened, id: c.link)!
		c.advance(kind: .wake, at_ms: 1)!
		c.advance(kind: .received, id: c.link, at_ms: 2)!
		c.advance(kind: .timer, id: c.timer, at_ms: 2 + elapsed)!
		assert (c.status() == .connected) == (elapsed == 25000)
		assert (c.timer == 0) == (elapsed == 25000)
	}
	mut loop := ConnectionLoop{}
	last := max_i64 - 26000
	loop.advance(kind: .start, at_ms: last)!
	assert loop.due_ms == last + 20000
	loop.advance(kind: .opened, id: loop.link, at_ms: last)!
	loop.advance(kind: .wake, at_ms: last)!
	assert loop.due_ms == last + 25001
	before := loop
	if _ := loop.advance(kind: .closed, at_ms: last + 1, id: loop.link) { assert false }
	assert loop == before
}
