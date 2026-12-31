module roomterminal

// Pi terminal-route.ts, unseen.ts and output-wait.ts (MIT, docs/vroom/PI-LICENSE).
import encoding.utf8
import hashish.internal.contracts

fn valid_terminal_id(id string) bool {
	return id.len in 1 .. 65 && id.bytes().all(it.is_letter() || it.is_digit() || it in [
		`-`,
		`_`,
	])
}

pub fn terminal_route(parts []string) !string {
	if parts.len == 0 { return '' }
	if parts.len != 1 || !valid_terminal_id(parts[0]) { return error(store_refused) }
	return parts[0]
}

pub fn terminal_parts(id string) ![]string {
	if id == '' { return []string{} }
	if !valid_terminal_id(id) { return error(store_refused) }
	return [id]
}

struct SeenWindow {
	at    i64
	until i64
}

// Create one per pane, and discard on scope change. Output times use the
// server clock. The grace interval uses only the local monotonic clock.
pub struct TerminalActivity {
mut:
	seen map[string]SeenWindow
	last i64
}

pub fn (mut a TerminalActivity) update(windows []ToolWindow, output map[string]i64,
	shown string, now i64) ![]string {
	if now < a.last || now > 9007199254738991 { return error(store_refused) }
	mut unseen := []string{}
	mut seen := map[string]SeenWindow{}
	mut ids := map[string]bool{}
	for w in windows {
		id := w.terminal
		if !valid_terminal_id(id) || id in ids { return error(store_refused) }
		ids[id] = true
		prev := a.seen[id] or { SeenWindow{-1, 0} }
		changed := if w.ended >= 0 { w.ended } else { output[id] or { i64(-1) } }
		if changed < -1 || changed > 9007199254740991 { return error(store_refused) }
		if contracts.window_unseen(id == shown, prev.at >= 0, now, prev.until, prev.at, changed) {
			unseen << id
		}
		if changed < 0 {
			if prev.at >= 0 { seen[id] = prev }
			continue
		}
		seen[id] = if id == shown {
			SeenWindow{changed, now + 2000}
		} else if prev.at < 0 {
			SeenWindow{changed, now}
		} else if now < prev.until {
			SeenWindow{changed, prev.until}
		} else {
			prev
		}
	}
	a.seen = seen.move()
	a.last = now
	return unseen
}

// Host timers and a trusted matcher provide the events. The pure V
// decision chooses the reason returned to the worker.
pub fn terminal_wait_result(mode string, matched bool, closed bool, ended bool,
	settled bool, timeout bool) !string {
	if mode !in ['quiet', 'match', 'exit'] { return error(store_refused) }
	return ['', 'match', 'closed', 'exit', 'quiet', 'timeout'][contracts.window_wait(mode == 'match', matched, closed, ended, mode == 'quiet', settled, timeout)]
}

// A Pi-compatible matcher is supplied by the trusted adapter. It must
// validate the exact dialect that will run, before any terminal effect.
@[noinit]
pub struct TerminalWait {
pub:
	until       string
	timeout_ms  int
	pattern     string
	ignore_case bool
}

pub fn terminal_wait(wait string, fallback string, seconds f64, pattern string,
	ignore_case bool, valid fn (string, bool) bool) !TerminalWait {
	if wait !in ['', 'quiet', 'exit', 'none'] || fallback !in ['none', 'quiet']
		|| !(seconds >= 0 && seconds <= 120) || pattern.len > 4000
		|| !utf8.validate_str(pattern) || pattern.len_utf8() > 1000 {
		return error(store_refused)
	}
	ms := int(seconds * 1000.0 + 0.5)
	if pattern != '' {
		inline_mode := pattern.starts_with('(?i)')
		p := if inline_mode { pattern[4..] } else { pattern }
		ignore := inline_mode || ignore_case
		if p == '' || !valid(p, ignore) { return error(store_refused) }
		return TerminalWait{'match', ms, p, ignore}
	}
	chosen := if wait == '' { fallback } else { wait }
	return if chosen == 'none' {
		TerminalWait{}
	} else {
		TerminalWait{ until: chosen, timeout_ms: ms }
	}
}

// Only format addresses. The trusted connector separately checks the
// destination and attaches credentials after validating the endpoint.
pub fn terminal_socket(address string, host string, secure bool) !string {
	if address == '' || address.len > 8192 || !utf8.validate_str(address)
		|| address.bytes().any(it < 33 || it == 127 || it == 92 || it == 35) {
		return error(store_refused)
	}
	mut authority := host
	mut scheme := if secure { 'wss' } else { 'ws' }
	mut path := address
	if !address.starts_with('/') {
		protocol := address.all_before('://')
		if protocol !in ['https', 'http', 'wss', 'ws'] || !address.contains('://') {
			return error(store_refused)
		}
		scheme = if protocol in ['https', 'wss'] { 'wss' } else { 'ws' }
		tail := address.all_after('://')
		authority = tail.all_before('/')
		path = tail[authority.len..]
	}
	if authority.len !in 1 .. 321 || !authority.bytes().all(it.is_letter() || it.is_digit()
		|| it in [45, 46, 58, 91, 93]) || path.starts_with('//') {
		return error(store_refused)
	}
	return scheme + '://' + authority + path
}
