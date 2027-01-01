module roomplugins

// The host supplies admitted workspace rows, outermost first. Only
// candidates visible through the caller's own things list may be passed.
import hashish.internal.contracts

pub struct MailNetwork {
pub:
	thing  string
	place  string
	hidden bool
}

pub fn mail_network(rows []MailNetwork) !MailNetwork {
	for i := rows.len - 1; i >= 0; i-- {
		row := rows[i]
		if row.hidden { continue }
		if !mail_id(row.thing) || !mail_id(row.place) { return error(mail_denied) }
		return row
	}
	return MailNetwork{}
}

pub struct MailReference {
pub:
	network MailNetwork
	version u64
}

pub struct MailWatch {
mut:
	ref MailReference
	closed bool
}

// The host serializes events. When the reference changes, drop the old
// subscription and attach to the returned one. A failed network keeps its
// reference for retry. A failed list drops its subscription immediately.
pub fn (mut w MailWatch) follow(present bool, healthy bool, rows []MailNetwork) !MailReference {
	if w.closed { return error(mail_denied) }
	mut good := healthy
	network := if present && healthy {
		mail_network(rows) or {
			good = false
			MailNetwork{}
		}
	} else { MailNetwork{} }
	change := contracts.mail_follow(present, good, network.thing != '', w.ref.network == network)
	if change != 1 {
		if w.ref.version == ~u64(0) {
			w.close()
			return error(mail_denied)
		}
		w.ref = MailReference{network, w.ref.version + 1}
	}
	if !present || !good { return error(mail_denied) }
	return w.ref
}

pub fn (w MailWatch) current() MailReference {
	return w.ref
}

pub fn (w MailWatch) show(ref MailReference, settings ToolSettings) bool {
	return contracts.mail_show(!w.closed && ref.network.thing != '' && w.ref == ref, settings.present,
		'send' !in settings.disabled, 'answer' !in settings.disabled, 'stop' !in settings.disabled)
}

pub fn (mut w MailWatch) close() {
	w.closed = true
	w.ref = MailReference{}
}

// The host owns only the subscription handles. Stop the old watch before
// releasing it, even on a list error. A network error remains retryable.
pub struct MailFollower {
mut:
	watch MailWatch
	stop  ?fn ()
}

pub fn (mut f MailFollower) update(present bool, healthy bool, rows []MailNetwork,
	hold fn (MailReference) !fn ()) !MailReference {
	old := f.watch.current()
	ref := f.watch.follow(present, healthy, rows) or {
		f.release()
		return err
	}
	if ref == old { return ref }
	f.release()
	if ref.network.thing != '' {
		callback := hold(ref) or {
			f.watch.follow(false, false, []) or {}
			return err
		}
		f.stop = callback
	}
	return ref
}

fn (mut f MailFollower) release() {
	stop := f.stop or { return }
	f.stop = none
	stop()
}

pub fn (f MailFollower) current(ref MailReference) bool {
	return ref.network.thing != '' && ref == f.watch.current()
}

pub fn (mut f MailFollower) close() {
	f.watch.close()
	f.release()
}
