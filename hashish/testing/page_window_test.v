module testing

import hashish.internal.contracts
import json2

struct WindowTrace {
	revision   string
	digest     string
	dimensions [][]int
	signals    []SignalTrace
	captures   []PointerTrace
}

struct SignalTrace {
	action     string
	subscribed int
	hits       int
	remaining  int
	closed     int
}

struct PointerTrace {
	kind     string
	stop     bool
	transfer bool
	before   []bool
	local    []bool
	later    []bool
	after    []bool
	released []bool
}

fn window_trace() !WindowTrace {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-page-window.json').to_string()
	source := json2.decode[WindowTrace](raw, strict: true)!
	assert source.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert source.digest == 'f123274cb1238b075cf273a45a38a4b249537b7c2ff8159bde7c3aecc58ec494'
	return source
}

fn new_recording() !RecordedWindow {
	return recorded_window([PageLocation{ path: '/start' }], 0)!
}

fn test_window_sizing_uses_the_first_matching_rule_and_no_layout() ! {
	mut page := new_recording()!
	dom := page.dom()
	a := '[data-scroller]'
	b := '[data-wide]'
	mut sizes := [ElementSize{a, 800, 600}, ElementSize{b, 0, 300}]
	dom.set_sizes(sizes)!
	sizes.clear()
	mut observed := [][]int{}
	for matches in [[a], [b], [b, a], []string{}] {
		box := dom.element()!.client_size(matches)
		observed << [box.height, box.width]
	}
	assert observed == window_trace()!.dimensions
	if _ := dom.set_sizes([ElementSize{'a', -1, 0}]) {
		assert false
	}
	target := dom.element()!
	assert target.client_size([a]).width == 600
	page.end()
	assert target.client_size([a]) == ClientSize{}
}

struct WindowLog {
mut:
	hits     int
	local    []bool
	later    []bool
	sequence []string
}

fn test_signal_lifetimes_in_a_recorded_window() ! {
	trace := window_trace()!
	assert trace.signals.len == 5
	for row in trace.signals {
		mut page := new_recording()!
		doc := page.dom().document()
		signal := window_signal()
		if row.action == 'pre-aborted' { signal.abort() }
		mut log := &WindowLog{}
		opts := WindowOptions{ signal: signal, once: row.action == 'once' }
		for kind in ['x', 'y', 'z'] {
			doc.listen(kind, 'observer', opts, fn [mut log] (_ WindowEvent) !bool {
				log.hits++
				return false
			})!
		}
		assert signal.state.hosts.len == row.subscribed
		if row.action == 'aborted' { signal.abort() }
		if row.action == 'removed' { doc.remove('x', 'observer') }
		for _ in 0 .. 2 { doc.dispatch(WindowEvent{ kind: 'x' })! }
		assert log.hits == row.hits
		assert signal.state.hosts.len == row.remaining
		page.end()
		page.end()
		assert signal.state.hosts.len == row.closed
		assert signal.aborted() == (row.action in ['aborted', 'pre-aborted'])
		assert doc.dom.state.listeners.len == 0
	}
}

fn pointer_snapshot(first WindowTarget, second WindowTarget) []bool {
	return [first.has_pointer_capture(1), second.has_pointer_capture(1), first.has_pointer_capture(2)]
}

fn test_window_captures_during_and_after_pointer_dispatch() ! {
	trace := window_trace()!
	assert trace.captures.len == 12
	for row in trace.captures {
		mut page := new_recording()!
		dom := page.dom()
		first := dom.element()!
		second := dom.element()!
		mut log := &WindowLog{}
		first.set_pointer_capture(1)
		first.set_pointer_capture(2)
		assert pointer_snapshot(first, second) == row.before
		if row.transfer {
			second.set_pointer_capture(1)
			first.release_pointer_capture(1)
		}
		stop := row.stop
		first.listen(row.kind, 'button', WindowOptions{}, fn [first, second, stop, mut log] (_ WindowEvent) !bool {
			log.local = pointer_snapshot(first, second)
			return stop
		})!
		dom.window().listen(row.kind, 'later', WindowOptions{}, fn [first, second, mut log] (_ WindowEvent) !bool {
			log.later = pointer_snapshot(first, second)
			return false
		})!
		first.dispatch(WindowEvent{row.kind, 1, true})!
		assert log.local == row.local
		assert log.later == row.later
		assert pointer_snapshot(first, second) == row.after
		second.release_pointer_capture(1)
		first.release_pointer_capture(1)
		first.release_pointer_capture(2)
		assert pointer_snapshot(first, second) == row.released
		page.end()
	}
}

fn test_window_removes_once_first_and_skips_replaced_or_aborted_callbacks() ! {
	mut page := new_recording()!
	doc := page.dom().document()
	signal := window_signal()
	mut log := &WindowLog{}
	doc.listen('begin', 'self', WindowOptions{ once: true }, fn [doc, signal, mut log] (event WindowEvent) !bool {
		log.sequence << 'self'
		signal.abort()
		doc.remove('begin', 'later')
		doc.listen('begin', 'later', WindowOptions{}, fn [mut log] (_ WindowEvent) !bool {
			log.sequence << 'replacement'
			return false
		})!
		doc.dispatch(event)!
		return true
	})!
	for key in ['self', 'later', 'aborted'] {
		doc.listen('begin', key, WindowOptions{ signal: signal }, fn [mut log] (_ WindowEvent) !bool {
			log.sequence << 'stale'
			return false
		})!
	}
	doc.listen('begin', 'peer', WindowOptions{}, fn [mut log] (_ WindowEvent) !bool {
		log.sequence << 'peer'
		return false
	})!
	page.dom().window().listen('begin', 'bubble', WindowOptions{}, fn [mut log] (_ WindowEvent) !bool {
		log.sequence << 'bubble'
		return false
	})!
	doc.dispatch(WindowEvent{ kind: 'begin', bubbles: true })!
	assert log.sequence == ['self', 'peer', 'replacement', 'bubble', 'peer']
	page.end()
}

fn test_windows_share_a_signal_and_drop_references_on_abort_or_close() ! {
	mut left := new_recording()!
	mut right := new_recording()!
	a := left.dom().element()!
	b := right.dom().element()!
	signal := window_signal()
	mut log := &WindowLog{}
	for el in [a, b] {
		el.listen('show', 'log', WindowOptions{ signal: signal }, fn [mut log] (_ WindowEvent) !bool {
			log.hits++
			return false
		})!
		el.set_pointer_capture(0)
	}
	assert signal.state.hosts.len == 2
	left.end()
	assert signal.state.hosts.len == 1
	assert !a.has_pointer_capture(0) && b.has_pointer_capture(0)
	a.set_pointer_capture(0)
	assert !a.has_pointer_capture(0)
	if _ := a.dispatch(WindowEvent{ kind: 'show' }) {
		assert false
	}
	if _ := a.listen('show', 'log', WindowOptions{}, fn (_ WindowEvent) !bool { return false }) {
		assert false
	}
	b.dispatch(WindowEvent{ kind: 'show' })!
	assert log.hits == 1
	signal.abort()
	signal.abort()
	b.dispatch(WindowEvent{ kind: 'show' })!
	assert log.hits == 1
	assert signal.state.hosts.len == 0 && right.dom().state.signals.len == 0
	right.end()
}

fn test_pointer_cleanup_after_failure_and_transfer_during_dispatch() ! {
	mut page := new_recording()!
	first := page.dom().element()!
	second := page.dom().element()!
	first.listen('pointerup', 'drag', WindowOptions{}, fn [second] (event WindowEvent) !bool {
		second.set_pointer_capture(event.pointer_id)
		return error('observer failed')
	})!
	first.set_pointer_capture(-1)
	mut failed := false
	first.dispatch(WindowEvent{'pointerup', -1, true}) or {
		assert err.msg() == 'observer failed'
		failed = true
	}
	assert failed
	assert !second.has_pointer_capture(-1) && !first.has_pointer_capture(-1)
	assert page.dom().state.pointers.len == 0
	page.end()
}

fn test_pointer_and_listener_bounds() {
	for mask in 0 .. 16 {
		open := mask & 1 != 0
		a := mask & 2 != 0
		b := mask & 4 != 0
		c := mask & 8 != 0
		step := contracts.page_pointer_change(open, a, b, c)
		assert step == if !open {
			0
		} else if a {
			2
		} else if b {
			1
		} else if c {
			2
		} else {
			0
		}
		for count in [-1, 0, 1, 1023, 1024, max_int] {
			code := contracts.page_listener_action(open, a, b, c, count)
			assert code == if !open || !a {
				2
			} else if b || c {
				0
			} else if count in 0 .. 1024 {
				1
			} else {
				2
			}
		}
	}
}

fn test_window_handler_removal_and_synchronous_close() ! {
	mut page := new_recording()!
	dom := page.dom()
	win := dom.window()
	mut log := &WindowLog{}
	win.listen('pagehide', 'exit', WindowOptions{}, fn [mut log] (_ WindowEvent) !bool {
		log.hits++
		return false
	})!
	win.dispatch(WindowEvent{ kind: 'pagehide' })!
	dom.window().dispatch(WindowEvent{ kind: 'pagehide' })!
	dom.window().remove('pagehide', 'exit')
	win.dispatch(WindowEvent{ kind: 'pagehide' })!
	assert log.hits == 2
	target := dom.element()!
	target.set_pointer_capture(1)
	target.listen('pointerup', 'close', WindowOptions{}, fn [dom] (_ WindowEvent) !bool {
		dom.close()
		return false
	})!
	target.listen('pointerup', 'too-late', WindowOptions{}, fn [mut log] (_ WindowEvent) !bool {
		log.hits++
		return false
	})!
	target.dispatch(WindowEvent{'pointerup', 1, true})!
	assert log.hits == 2
	assert !target.has_pointer_capture(1)
	page.end()
}
