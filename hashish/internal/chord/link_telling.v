module chord

// Port of packages/chord/src/link/telling.ts. A process exit may already
// signal termination to its owner, so end() suppresses the second signal.
import hashish.internal.contracts

pub struct TellingLinkEvents {
pub:
	link_lost   fn () @[required]
	link_closed fn () @[required]
}

@[noinit]
pub struct TellingLink {
mut:
	inner    ByteLink
	events   ?TellingLinkEvents
	closed   bool
	listener ?fn ()
}

pub fn telling_link(mut inner ByteLink, events TellingLinkEvents) &TellingLink {
	mut wrapped := &TellingLink{ inner: inner, events: events }
	inner.on_close(fn [mut wrapped] () {
		wrapped.peer_ended()
	})
	return wrapped
}

pub fn (mut w TellingLink) send(data []u8) {
	w.inner.send(data)
}

pub fn (mut w TellingLink) on_message(listener fn ([]u8)) {
	w.inner.on_message(listener)
}

pub fn (mut w TellingLink) on_close(listener fn ()) {
	if w.closed {
		listener()
		return
	}
	w.listener = listener
}

fn (mut w TellingLink) peer_ended() {
	notice := contracts.link_notice(w.closed, false, false)
	events := w.events
	listener := w.listener
	w.closed = true
	w.events = none
	w.listener = none
	if cb := listener { cb() }
	if owner := events {
		if notice == 2 { owner.link_closed() }
	}
}

fn (mut w TellingLink) terminate(silent bool) {
	if w.closed { return }
	notice := contracts.link_notice(w.closed, true, silent)
	w.closed = true
	events := w.events
	w.events = none
	if owner := events {
		if notice == 1 { owner.link_lost() }
	}
	w.inner.close()
}

pub fn (mut w TellingLink) close() {
	w.terminate(false)
}

pub fn (mut w TellingLink) end() {
	w.terminate(true)
}
