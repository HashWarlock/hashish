module roomterminal

// Trusted V client for a host-provided Chord connection. Based on
// packages/chord/src/node/tui/launcher.ts (MIT, docs/vroom/PI-LICENSE).
// The launcher never evaluates a script, handles a token or selects a URL.
import encoding.utf8
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.nativeprocess
import hashish.internal.roomfs

pub struct ClientHost {
pub:
	actions    ActionHost
	terminal   string
	connect    fn () !     @[required]
	disconnect fn ()       @[required]
	raw        fn (bool) ! @[required]
}

pub fn console_control() fn (bool) ! {
	mut device := &nativeprocess.ConsoleMode{}
	return fn [mut device] (enabled bool) ! { device.raw(enabled)! }
}

@[noinit]
pub struct TerminalClient {
	state &ClientState
}

struct ClientLease {
	host ClientHost
	wall fn () i64 @[required]
mut:
	connected    bool
	closing      bool
	stopped      bool
	checked      i64
	expires      i64 = max_i64
	reset_failed bool
}

struct ClientState {
	lease   &ClientLease
	actions Actions
mut:
	reader chord.FrameReader
	status ActionView
	raw    bool
	busy   bool
	code   int
}

fn (mut l ClientLease) approved() bool {
	if l.closing || l.stopped { return false }
	h := l.host.actions
	fresh := h.authorize(h.principal, h.product, h.room, 'terminal', l.host.terminal)
	now := l.wall()
	l.expires = contracts.consent_deadline(l.checked, now, l.expires, fresh)
	l.checked = now
	return l.expires > 0 && !l.closing && !l.stopped
}

fn (mut l ClientLease) live() bool {
	ok := l.approved()
	return contracts.tty_client_active(l.connected, ok, l.closing, l.stopped)
}

// The terminal capability is independent of any copy, open or attach
// grant. Check both on the last hop, including replies and redraws.
fn guarded_actions(mut l ClientLease) ActionHost {
	h := l.host.actions
	return ActionHost{
		...h
		authorize: fn [mut l] (a string, p string, r string, k string, t string) i64 {
			if !l.live() { return 0 }
			return l.host.actions.authorize(a, p, r, k, t)
		}
		post:      fn [mut l] (bytes []u8) ! {
			if !l.live() { return error(terminal_unavailable) }
			l.host.actions.post(bytes)!
		}
		display:   fn [mut l] (text string) ! {
			if text == chord.prompt_reset {
				l.host.actions.display(text) or {
					l.reset_failed = true
					return error(terminal_unavailable)
				}
				return
			}
			if !l.live() { return error(terminal_unavailable) }
			l.host.actions.display(text)!
		}
		clipboard: fn [mut l] (text string) ! {
			if !l.live() { return error(terminal_unavailable) }
			l.host.actions.clipboard(text)!
		}
		opener:    fn [mut l] (url string) ! {
			if !l.live() { return error(terminal_unavailable) }
			l.host.actions.opener(url)!
		}
	}
}

pub fn launch_terminal(host ClientHost, columns int, rows int) !TerminalClient {
	return start_client(host, columns, rows, action_wall, action_mono)!
}

fn start_client(host ClientHost, columns int, rows int, wall fn () i64, mono fn () i64) !TerminalClient {
	w, h := contracts.tty_dimension(columns, true), contracts.tty_dimension(rows, false)
	if !roomfs.valid_room(host.terminal) || w == 0 || h == 0 { return error(terminal_unavailable) }
	mut l := &ClientLease{ host: host, wall: wall, checked: wall() }
	actions := actions_with_clock(guarded_actions(mut l), wall, mono) or { return error(terminal_unavailable) }
	if !l.approved() { return error(terminal_unavailable) }
	host.connect() or {
		host.disconnect()
		return error(terminal_unavailable)
	}
	l.connected = true
	mut r := &ClientState{ lease: l, actions: actions }
	if !l.live() {
		host.disconnect()
		return error(terminal_unavailable)
	}
	host.raw(true) or {
		host.disconnect()
		return error(terminal_unavailable)
	}
	r.raw = true
	r.status = actions.resize(w, h) or {
		r.finish(1)
		return error(terminal_unavailable)
	}
	return TerminalClient{r}
}

fn (mut r ClientState) finish(code int) {
	mut l := r.lease
	if l.stopped { return }
	if !l.closing {
		l.closing = true
		r.code = code
	}
	if r.busy { return }
	l.stopped = true
	r.reader = chord.FrameReader{}
	r.actions.close()
	if r.raw {
		l.host.raw(false) or { r.code = 1 }
		r.raw = false
	}
	if l.reset_failed { r.code = 1 }
	l.connected = false
	l.host.disconnect()
}

// Stop is idempotent, including from a callback. Call it on EOF and
// from a defer on the owner loop, even if the transport failed.
pub fn (s TerminalClient) stop() int {
	mut r := s.state
	r.finish(0)
	return r.code
}

pub fn (s TerminalClient) exited() ?int {
	if s.state.lease.stopped { return s.state.code }
	return none
}

fn (mut r ClientState) invoke(kind string, text string, data []u8, columns int, rows int) ! {
	mut l := r.lease
	if !l.live() { return error(terminal_unavailable) }
	match kind {
		'tick' {}
		'input' {
			phase := if r.status.status == 'idle' {
				0
			} else if r.status.status == 'asking' {
				1
			} else {
				2
			}
			route := contracts.tty_client_input(!l.closing, phase, text.len, text.len <= 65536 && utf8.validate_str(text))
			if route == 1 {
				r.status = r.actions.apply('keyboard', chord.SandboxMessage{}, '', text, 0, 0)!
			} else if route == 2 {
				r.status = r.actions.key(r.status.ticket, text)!
				if r.status.status == 'ready' {
					if !l.live() { return error(terminal_unavailable) }
					r.status = r.actions.dispatch(r.status.ticket)!
				}
			} else {
				return error(terminal_unavailable)
			}
			if r.status.status == 'closed' { r.finish(r.status.code) }
		}
		'resize' {
			w, h := contracts.tty_dimension(columns, true), contracts.tty_dimension(rows, false)
			if w == 0 || h == 0 { return error(terminal_unavailable) }
			r.status = r.actions.resize(w, h)!
		}
		'receive' {
			for m in r.reader.push(data)! {
				if !l.live() { return error(terminal_unavailable) }
				match m.kind {
					'write', 'request' { r.status = r.actions.apply('sandbox', m, '', '', 0, 0)! }
					'exit' {
						r.finish(int(contracts.tty_client_exit(m.code)))
						return
					}
					else { return error(terminal_unavailable) }
				}
			}
		}
		else { return error(terminal_unavailable) }
	}
}

fn (s TerminalClient) run(kind string, text string, data []u8, columns int, rows int) ! {
	mut r := s.state
	if r.busy || r.lease.closing { return error(terminal_unavailable) }
	r.busy = true
	r.invoke(kind, text, data, columns, rows) or {
		r.busy = false
		r.finish(1)
		return error(terminal_unavailable)
	}
	r.busy = false
	if r.lease.closing { r.finish(r.code) }
}

pub fn (s TerminalClient) input(text string) ! {
	s.run('input', text, [], 0, 0)!
}

pub fn (s TerminalClient) receive(packet []u8) ! {
	s.run('receive', '', packet, 0, 0)!
}

pub fn (s TerminalClient) resize(columns int, rows int) ! {
	s.run('resize', '', [], columns, rows)!
}

pub fn (s TerminalClient) tick() ! {
	s.run('tick', '', [], 0, 0)!
}
