module roomplugins

import hashish.internal.contracts

// Only the observed columns needed to resume work. Conversation choices
// and agent permissions have separate owners. No report can change them.
pub struct SessionWork {
pub:
	incarnation     string
	seq             i64
	run             string = 'idle'
	busy            int
	active          bool
	wake_at         i64
	last_message_at i64
	answered_at     i64
}

// A whole snapshot starts from idle. Omitted changes preserve the old
// values. An explicit wake_at of zero clears a previously scheduled wake.
pub struct WorkReport {
pub:
	whole           bool
	seq             i64
	run             string
	busy            ?int
	active          ?bool
	wake_at         ?i64
	last_message_at i64
	answered_at     i64
}

pub struct WorkReply {
pub:
	kind string
	seq  i64
}

fn work_clock(value i64) bool {
	return value >= 0 && value <= 9007199254740991
}

pub fn (w SessionWork) valid() bool {
	return w.run in ['idle', 'busy', 'stopped', 'failed'] && w.busy >= 0
		&& work_clock(w.seq) && work_clock(w.wake_at) && work_clock(w.last_message_at)
		&& work_clock(w.answered_at) && ((w.seq == 0 && w == SessionWork{})
		|| (w.seq > 0 && w.incarnation.len in 1 .. 129 && w.incarnation.bytes().all(it.is_alnum()
			|| it in [45, 46, 58, 95])))
}

pub fn (w SessionWork) pending() bool {
	return contracts.session_pending(w.busy, w.active, w.wake_at)
}

pub fn (w SessionWork) observe(incarnation string, current bool, report WorkReport) !(WorkReply, SessionWork) {
	if !w.valid() || !work_clock(report.seq) || report.seq == 0
		|| !work_clock(report.last_message_at) || !work_clock(report.answered_at) {
		return error('Invalid session report')
	}
	decision := contracts.session_report_fence(current, incarnation == w.incarnation,
		report.whole, w.seq, report.seq)
	match decision {
		0 { return WorkReply{ kind: 'stale' }, w }
		1 { return WorkReply{ kind: 'sendWhole' }, w }
		2 { return WorkReply{'behind', w.seq}, w }
		else {}
	}
	run := if report.run != '' {
		report.run
	} else if report.whole {
		'idle'
	} else {
		w.run
	}
	observed := SessionWork{
		incarnation:     incarnation
		seq:             report.seq
		run:             run
		busy:            int(contracts.session_observed_value(report.whole, report.busy != none,
			w.busy, report.busy or { 0 }))
		active:          contracts.session_observed_value(report.whole, report.active != none,
			int(w.active), int(report.active or { false })) == 1
		wake_at:         contracts.session_observed_value(report.whole, report.wake_at != none,
			w.wake_at, report.wake_at or { i64(0) })
		last_message_at: contracts.session_observed_time(w.last_message_at, report.last_message_at)
		answered_at:     contracts.session_observed_time(w.answered_at, report.answered_at)
	}
	if !observed.valid() { return error('Invalid session report') }
	return WorkReply{ kind: 'applied' }, observed
}
