module roomterminal

import hashish.internal.contracts

// Whole packets only. Keep a moving head so that many one-byte writes
// against a full queue don't require shifting 64 KiB on every key.
fn (mut r ProgramState) shift() HeldKey {
	item := r.held[r.first]
	r.pending -= item.data.len
	r.held[r.first] = HeldKey{}
	r.first++
	if r.first == r.held.len {
		r.first = 0
		r.held.clear()
	} else if r.first >= 64 && r.first * 2 >= r.held.len {
		r.held = r.held[r.first..].clone()
		r.first = 0
	}
	return item
}

fn (mut r ProgramState) forget(id i64) {
	if r.pending == 0 { return }
	mut keep := []HeldKey{}
	for item in r.held[r.first..] {
		if item.owner == id {
			r.pending -= item.data.len
		} else {
			keep << item
		}
	}
	r.held = keep
	r.first = 0
}

fn (mut r ProgramState) resume_input() ! {
	for r.pending > 0 {
		// Consume before writing. An error leaves only unsent packets.
		key := r.shift()
		mut v := r.viewers[key.owner] or { continue }
		allowed := r.check(mut v, false) && v.use
		if contracts.tty_resume_key(key.owner, v.id, allowed, r.active(r.feed)) {
			r.transmit(key.data)!
		}
	}
	r.alone()
}

// The socket identity comes from watch(). The caller can supply bytes
// but cannot select another principal or transfer its input authority.
pub fn (s TerminalViewer) input(data []u8) !bool {
	mut r := s.state
	mut v := s.view
	r.enter()!
	defer { r.leave() }
	if !r.check(mut v, false) {
		r.alone()
		return false
	}
	route := contracts.tty_input(!r.ended, v.use, r.attached, data.len)
	if route == 0 { return false }
	r.drive_view(mut v, true)
	if v.code != 0 { return false }
	if route == 2 {
		r.transmit(data)!
		return true
	}
	for {
		total := contracts.tty_pending(r.pending, data.len)
		if total < 0 { return error(terminal_unavailable) }
		if total > 0 {
			r.held << HeldKey{ owner: v.id, data: data.clone() }
			r.pending = total
			return true
		}
		r.shift()
	}
	return false
}
