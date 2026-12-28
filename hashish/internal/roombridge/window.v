module roombridge

// Desktop lifecycle port of spec/reference-window.ts (MIT, docs/vroom/PI-LICENSE).
// Events are trusted browser observations. The wire cannot inject a result
// for a login check, a retry decision or a user-requested fallback.
import hashish.internal.contracts

pub struct WindowEvent {
pub:
	kind     string
	document bool
	settled  bool
	measured bool
	result   string
	route    string
}

pub struct Effect {
pub:
	kind  string
	route string
}

pub struct View {
pub:
	state     string
	recovered bool
	reason    string
	slow      bool
}

struct Window {
mut:
	state              string = 'connecting'
	recovered          bool
	route              string = '/'
	document           bool
	navigating         bool
	refused_once       bool
	hello_owed         bool
	retry              string = 'clear'
	slow               bool
	signed_out_pending bool
	reason             string
	gone               bool
}

fn (w &Window) view() View {
	return View{
		state:     w.state
		recovered: w.recovered
		reason:    if w.state == 'fallback' {
			w.reason
		} else {
			''
		}
		slow:      w.state == 'loading' && w.slow
	}
}

fn effects(kinds ...string) []Effect {
	return kinds.map(Effect{ kind: it })
}

fn (mut w Window) learn(route string) {
	if restorable(route) { w.route = route }
}

fn (mut w Window) move(state string) {
	if state == 'loading' && w.state != 'loading' { w.slow = false }
	w.state = state
}

fn (mut w Window) loading() {
	w.move('loading')
	w.document = false
	w.navigating = true
	w.retry = 'clear'
	w.signed_out_pending = false
}

fn (mut w Window) fallback(reason string, page bool) {
	if w.state !in ['loading', 'shown'] {
		w.navigating = false
		w.retry = 'clear'
	}
	w.move('fallback')
	w.reason = reason
	w.document = page
	if !page { w.signed_out_pending = false }
}

fn (mut w Window) need_view() []Effect {
	if !w.gone { return [] }
	w.gone = false
	return effects('recreate')
}

fn (mut w Window) recover(kind string, route string) []Effect {
	page := w.state in ['loading', 'shown']
	gone := kind == 'browserGone'
	if gone || kind == 'lost' { w.learn(route) }
	mut out := if page { effects('giveAgain') } else { []Effect{} }
	mode := contracts.bridge_recover(w.recovered, kind == 'crashed', gone)
	w.recovered = true
	match mode {
		0 {
			w.fallback(if kind == 'lost' { 'unreachable' } else { 'crashed' }, kind == 'lost' && page && w.document)
			if gone { w.gone = true }
		}
		1 {
			w.move('waitingForPi')
			out << Effect{ kind: 'wait' }
		}
		2 {
			w.loading()
			out << Effect{ kind: 'reload' }
		}
		else {
			out << Effect{ kind: 'recreate' }
			if page {
				w.loading()
				out << Effect{ kind: 'load', route: w.route }
			} else {
				w.move('connecting')
				out << Effect{ kind: 'ask' }
			}
		}
	}
	return out
}

fn (mut w Window) login(event WindowEvent) []Effect {
	match event.kind {
		'connected' {
			if w.state != 'connecting' { return [] }
			w.move('opening')
			w.document = false
			return effects('open')
		}
		'noPi' {
			if w.state != 'connecting' { return [] }
			w.move('waitingForPi')
			return effects('wait')
		}
		'waited' {
			if w.state != 'waitingForPi' { return [] }
			w.move('connecting')
			return effects('ask')
		}
		'committed' {
			if w.state == 'opening' { w.document = event.document }
		}
		'navigationEnded' {
			if w.state != 'opening' || !event.settled { return [] }
			if !w.document { return w.recover('lost', '') }
			w.move('checking')
			return effects('check')
		}
		'checked', 'redeemed' {
			redeem := event.kind == 'redeemed'
			if (redeem && w.state != 'redeeming') || (!redeem && w.state != 'checking') {
				return []
			}
			success := event.result == if redeem { 'kept' } else { 'valid' }
			bad := !success && event.result != 'refused' && (redeem || event.result != 'none')
			match contracts.bridge_login(success, bad, redeem, w.refused_once) {
				1 {
					if event.measured {
						w.loading()
						return [Effect{ kind: 'load', route: w.route }]
					}
					w.move('measuring')
					w.hello_owed = false
				}
				2 {
					w.move('redeeming')
					w.refused_once = redeem
					return effects('redeem')
				}
				3 { return w.recover('lost', '') }
				else { w.fallback('signInRefused', false) }
			}
		}
		'browserGone' { return w.recover(event.kind, event.route) }
		'runStarted' {
			w.move('connecting')
			return effects('giveAgain', 'ask')
		}
		else {}
	}
	return []
}

fn (mut w Window) take(e WindowEvent) []Effect {
	if w.state in ['connecting', 'waitingForPi', 'opening', 'checking', 'redeeming'] {
		return w.login(e)
	}
	if e.kind == 'signInStarted' {
		w.learn(e.route)
		w.recovered = false
		w.signed_out_pending = false
		w.move('connecting')
		mut out := effects('giveAgain')
		out << w.need_view()
		out << Effect{ kind: 'ask' }
		return out
	}
	if w.state == 'measuring' {
		match e.kind {
			'measured' {
				mut out := w.need_view()
				w.loading()
				out << Effect{ kind: 'load', route: w.route }
				if w.hello_owed { out << Effect{ kind: 'hello' } }
				return out
			}
			'committed' {
				if e.document { w.hello_owed = true }
			}
			'browserGone' {
				w.hello_owed = false
				w.gone = true
			}
			else {}
		}
		return []
	}
	fallback := w.state == 'fallback'
	if w.state == 'signedOut' || fallback {
		if e.kind == 'browserGone' {
			w.learn(e.route)
			w.gone = true
		}
		if !fallback { return [] }
		if e.kind in ['crashed', 'browserGone'] {
			w.document = false
			w.signed_out_pending = false
			return []
		}
	}
	match e.kind {
		'committed' {
			w.signed_out_pending = false
			w.navigating = w.navigating && !e.settled
			w.document = e.document
			w.retry = 'clear'
			if !fallback {
				w.move('loading')
				return effects('hello')
			}
		}
		'navigationStarted' { w.navigating = true }
		'navigationEnded' {
			w.navigating = !e.settled
			if !e.settled { return [] }
			if w.signed_out_pending {
				w.signed_out_pending = false
				w.move('signedOut')
			}
			if w.retry == 'owed' {
				w.retry = 'asking'
				return effects('hello')
			}
		}
		'delivered' {
			if w.retry == 'asking' { w.retry = 'clear' }
		}
		'scriptFailed' {
			match contracts.bridge_failure(w.navigating, w.retry == 'asking', w.state == 'shown', fallback) {
				1 { w.retry = 'owed' }
				2 {
					w.retry = 'asking'
					return effects('hello')
				}
				3 {
					w.retry = 'clear'
					w.fallback('notReady', w.document)
				}
				else {
					if fallback { w.retry = 'clear' }
				}
			}
		}
		'ready', 'showAnyway' {
			show := if e.kind == 'ready' {
				w.state == 'loading'
			} else {
				contracts.bridge_show(w.state == 'signedOut', w.document, w.state == 'loading', w.slow, fallback)
			}
			if show {
				w.move('shown')
				w.recovered = false
			}
		}
		'signedOut' {
			if fallback || (w.state != 'shown' && !w.document) { return [] }
			if w.navigating { w.signed_out_pending = true } else { w.move('signedOut') }
		}
		'crashed', 'browserGone', 'lost' {
			if !fallback { return w.recover(e.kind, e.route) }
		}
		'slow' {
			if w.state == 'loading' { w.slow = true }
		}
		else {}
	}
	return []
}
