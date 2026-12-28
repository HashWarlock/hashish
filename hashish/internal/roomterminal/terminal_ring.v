module roomterminal

// Absolute machine offsets, including gaps. Roam terminals/output-ring.ts
// (MIT, docs/vroom/PI-LICENSE). Snapshots and resize events are not output.
import hashish.internal.contracts

pub struct TerminalHistory {
pub:
	data    []u8
	skipped i64
	next    i64
}

struct TerminalRing {
mut:
	buffer []u8
	start  i64
	end    i64
}

fn (mut r TerminalRing) skip(offset i64) {
	if offset <= r.end { return }
	r.start = offset
	r.end = offset
}

// The feed has discarded the overlap. Keep only the newest capacity
// bytes even if one machine packet is larger than the entire ring.
fn (mut r TerminalRing) append(bytes []u8) ! {
	capacity := r.buffer.len
	end := contracts.terminal_bill(r.end, bytes.len)
	start := contracts.tty_oldest(r.start, end, capacity)
	if start < 0 { return error(terminal_unavailable) }
	kept := if bytes.len > capacity { bytes[bytes.len - capacity..] } else { bytes }
	at := int((end - kept.len) % capacity)
	first := contracts.tty_first_part(at, kept.len, capacity)
	if first < 0 { return error(terminal_unavailable) }
	copy(mut r.buffer[at..at + first], kept[..first])
	if first < kept.len {
		copy(mut r.buffer[..kept.len - first], kept[first..])
	}
	r.start = start
	r.end = end
}

fn (r &TerminalRing) since(cursor i64) !TerminalHistory {
	begin := contracts.tty_read_at(r.start, r.end, cursor)
	if begin < 0 || r.buffer.len == 0 { return error(terminal_unavailable) }
	n := int(r.end - begin)
	at := int(begin % r.buffer.len)
	first := contracts.tty_first_part(at, n, r.buffer.len)
	if first < 0 { return error(terminal_unavailable) }
	mut data := []u8{len: n}
	copy(mut data[..first], r.buffer[at..at + first])
	if first < n { copy(mut data[first..], r.buffer[..n - first]) }
	return TerminalHistory{
		data:    data
		skipped: if cursor < r.start { r.start - cursor } else { i64(0) }
		next:    r.end
	}
}
