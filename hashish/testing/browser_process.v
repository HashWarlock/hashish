module testing

import hashish.internal.contracts

// A trusted test host owns the browser child, clock and private directory.
// It serializes these events. No PID, path, command, cookie or URL is a
// control input. At most one owned generation can exist in a run.
@[noinit]
pub struct BrowserProcess {
	state &BrowserLifetime
}

@[heap]
struct BrowserLifetime {
	runner bool
mut:
	ended      bool
	generation int
	issued     int
	live       map[int]bool
	phase      string = 'idle'
	last       i64
	since      i64
}

pub struct BrowserObservation {
pub:
	event      string
	generation int
	page       int
	ms         i64
	same       bool
	helpers    bool
}

pub struct BrowserInstruction {
pub:
	action     string
	generation int
	page       int
}

pub fn browser_process(runner bool) BrowserProcess {
	return BrowserProcess{&BrowserLifetime{runner: runner}}
}

fn (s &BrowserLifetime) instruction(action string, page int) BrowserInstruction {
	return BrowserInstruction{action, s.generation, page}
}

fn (mut s BrowserLifetime) stopping(now i64) BrowserInstruction {
	s.live.clear()
	s.since = now
	if s.phase == 'starting' {
		s.phase = 'cancel'
		return s.stop_step(now, false)
	}
	s.phase = 'closing'
	return s.instruction('close', 0)
}

fn (mut s BrowserLifetime) stop_step(now i64, exited bool) BrowserInstruction {
	step := contracts.browser_stop_step(s.generation > 0, exited, s.phase == 'cancel',
		s.phase == 'term', s.phase == 'kill', now - s.since)
	match step {
		1 { s.phase = 'term' }
		2 { s.phase = 'kill' }
		3 {
			s.phase = 'cleanup'
			s.live.clear()
		}
		else { return s.instruction('wait', 0) }
	}
	s.since = now
	return s.instruction(s.phase, 0)
}

// A release uses both the current generation and the page number. Profile
// cleanup requires a fresh directory identity check even on a retry.
pub fn (process BrowserProcess) observe(o BrowserObservation) !BrowserInstruction {
	mut s := process.state
	if o.generation != s.generation || o.ms < s.last || o.ms < 0
		|| (o.event != 'release' && o.page != 0) { return error(page_unavailable) }
	match o.event {
		'acquire' {
			id := contracts.browser_page_number(s.ended, s.issued, s.live.len)
			step := contracts.browser_acquire(s.ended, s.phase == 'idle', s.phase == 'ready',
				s.generation, s.live.len, id > 0)
			if step == 0 { return error(page_unavailable) }
			s.issued = id
			s.live[id] = true
			s.last = o.ms
			if step == 1 {
				s.generation++
				s.phase = 'starting'
				s.since = o.ms
				return s.instruction('launch', id)
			}
			return s.instruction('reuse', id)
		}
		'ready' {
			if s.phase != 'starting' || s.ended { return error(page_unavailable) }
			s.phase = 'ready'
		}
		'release' {
			if s.phase != 'ready' || !contracts.browser_page_live(s.ended, s.issued,
				o.page, o.page in s.live) { return error(page_unavailable) }
			s.live.delete(o.page)
		}
		'finish' {
			s.ended = true
			if s.phase !in ['ready', 'starting'] {
				s.last = o.ms
				return s.instruction(if s.phase == 'idle' { 'done' } else { 'wait' }, 0)
			}
		}
		'failed' {
			if s.phase !in ['ready', 'starting'] { return error(page_unavailable) }
		}
		'exit', 'tick' {
			if s.phase !in ['closing', 'term', 'kill']
				&& !(o.event == 'exit' && s.phase in ['ready', 'starting']) {
				return error(page_unavailable)
			}
			s.last = o.ms
			return s.stop_step(o.ms, o.event == 'exit')
		}
		'profile' {
			if s.phase != 'cleanup' || !o.same { return error(page_unavailable) }
			s.last = o.ms
			if !contracts.browser_remove_profile(o.same, true, o.helpers, o.ms - s.since) {
				return s.instruction('wait', 0)
			}
			s.phase = 'removing'
			return s.instruction('remove', 0)
		}
		'removed', 'retry' {
			if s.phase != 'removing' { return error(page_unavailable) }
			s.last = o.ms
			s.phase = if o.event == 'retry' { 'cleanup' } else { 'idle' }
			return s.instruction(if s.phase == 'idle' { 'done' } else { 'wait' }, 0)
		}
		else { return error(page_unavailable) }
	}
	s.last = o.ms
	if contracts.browser_retire_process(s.ended, s.runner, s.phase == 'starting',
		o.event == 'failed', s.live.len) {
		return s.stopping(o.ms)
	}
	return s.instruction('keep', 0)
}
