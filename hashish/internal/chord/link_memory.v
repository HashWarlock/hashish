module chord

// Two endpoints on one explicitly pumped loop. A send schedules a delivery,
// never a recursive call into the peer. Like Pi's microtask queue, both
// directions share the same FIFO and dispatch on the owning thread.
struct MemoryDelivery {
	side int
	end  bool
	data []u8
}

@[heap]
struct MemoryLane {
mut:
	ends     [2]LinkEnd
	tasks    []MemoryDelivery
	head     int
	bytes    int
	dispatch bool
}

@[noinit]
pub struct MemoryLink {
	side int
mut:
	lane &MemoryLane
}

pub fn memory_link_pair() (&MemoryLink, &MemoryLink) {
	lane := &MemoryLane{}
	return &MemoryLink{0, lane}, &MemoryLink{1, lane}
}

pub fn (m &MemoryLink) is_closed() bool {
	return m.lane.ends[m.side].is_closed()
}

pub fn (mut m MemoryLink) on_message(listener fn ([]u8)) {
	m.lane.ends[m.side].on_message(listener)
}

pub fn (mut m MemoryLink) on_close(listener fn ()) {
	m.lane.ends[m.side].on_close(listener)
}

pub fn (mut m MemoryLink) send(data []u8) {
	if m.is_closed() { return }
	if !link_can_enqueue(m.pending(), m.lane.bytes, data.len) {
		m.close()
		return
	}
	// Own the bytes until delivery even if the sender reuses its buffer.
	m.lane.tasks << MemoryDelivery{ side: 1 - m.side, data: data[..data.len].clone() }
	m.lane.bytes += data.len
}

fn (mut lane MemoryLane) close_side(side int) {
	if lane.ends[side].is_closed() { return }
	lane.ends[side].ended()
	// Each end schedules at most one close. It needs no message credit.
	lane.tasks << MemoryDelivery{ side: 1 - side, end: true }
}

pub fn (mut m MemoryLink) close() {
	m.lane.close_side(m.side)
}

// pending includes peer termination notifications waiting for a turn.
pub fn (m &MemoryLink) pending() int {
	return m.lane.tasks.len - m.lane.head
}

// pump runs up to limit scheduled tasks, in order, including any appended
// by a callback. It returns the number consumed. A nested pump is inert.
pub fn (mut m MemoryLink) pump(limit int) int {
	if m.lane.dispatch || limit < 1 { return 0 }
	m.lane.dispatch = true
	defer { m.lane.dispatch = false }
	mut consumed := 0
	for consumed < limit && m.pending() > 0 {
		slot := m.lane.head
		task := m.lane.tasks[slot]
		// Clear the backing slot BEFORE invoking callbacks so a two-deep
		// stream never accumulates all previously delivered payloads.
		m.lane.tasks[slot] = MemoryDelivery{}
		m.lane.head++
		m.lane.bytes -= task.data.len
		if m.pending() == 0 {
			m.lane.tasks.clear()
			m.lane.head = 0
		} else if m.lane.head >= 64 && m.lane.head >= m.pending() {
			m.lane.tasks = m.lane.tasks[m.lane.head..].clone()
			m.lane.head = 0
		}
		consumed++
		if task.end {
			m.lane.ends[task.side].ended()
		} else if !m.lane.ends[task.side].deliver(task.data) {
			m.lane.close_side(task.side)
		}
	}
	return consumed
}
