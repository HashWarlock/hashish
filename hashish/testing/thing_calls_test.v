module testing

import context
import json2
import time

struct CallValues {
	running int
	starts  i64
}

struct CallReference {
	revision string
	suites   []string
	marks    []CallValues
	quiet    []bool
	sizes    []int
	rounds   []int
	reruns   int
}

fn call_reference() !CallReference {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-thing-calls.json').to_string()
	data := json2.decode[CallReference](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.suites.len == 17
	return data
}

fn call_server() !Host {
	return test_server(Options{
		recording: true
		plugins:   [Plugin{ name: 'pi.things' }, Plugin{ name: 'demo.kind' },
			Plugin{ name: 'demo.records' }]
	})
}

fn hold_thing_call_target(calls ThingCalls, started chan bool, release chan bool) !string {
	return calls.run('card', 'board', fn [started, release] () !string {
		started <- true
		select {
			_ := <-release {
			}
			10 * time.second {
				return error('test callback timed out')
			}
		}
		return 'done'
	})
}

fn await_idle(w ThingWatch, ctx context.Context) bool {
	w.idle(ctx) or { return false }
	return true
}

fn expect_subscriber(w ThingWatch) ! {
	clock := time.new_stopwatch()
	for {
		b := w.book
		b.gate.lock()
		obs := b.watched[w.sub.id] or {
			b.gate.unlock()
			return error('watch disappeared')
		}
		ready := obs.idle.len > 0
		b.gate.unlock()
		if ready { return }
		if clock.elapsed() > 5 * time.second { return error('idle wait did not register') }
		time.sleep(time.millisecond)
	}
}

fn test_pi_call_marks_shared_watches_and_errors() ! {
	source := call_reference()!
	h := call_server()!
	defer { h.close() or {} }
	calls := h.thing_calls()!
	card := calls.watch('card')!
	board := calls.watch('board')!
	same := calls.watch('card')!
	first := card.mark()!
	if _ := same.quiet_since(first) {
		assert false
	}
	mut b := h.instance.thing_activity
	mut values := []CallValues{}
	mut sizes := []int{}
	mut quiet := []bool{}
	for i in 0 .. 5 {
		match i {
			1 { b.begin('card', 'board')! }
			2 { b.begin('board', 'board')! }
			3 { b.end('card', 'board') }
			4 { b.end('board', 'board') }
			else {}
		}
		for w in [card, board] {
			m := w.mark()!
			values << CallValues{m.running, m.starts}
		}
		quiet << card.quiet_since(first)!
		sizes << calls.size()!
	}
	card.release()
	card.release()
	assert calls.size()! == 2
	if _ := card.mark() {
		assert false
	}
	same.release()
	board.release()
	sizes << calls.size()!
	assert values == source.marks
	assert quiet == source.quiet
	assert sizes == source.sizes
	n := 1
	suffix := 'ctx'
	assert calls.run('card', 'board', fn [n, suffix] () !string { return '${n} ${suffix}' })! == '1 ctx'
	if _ := calls.run('card', 'board', fn () !string { return error('refused') }) {
		assert false
	} else {
		assert err.msg() == 'refused'
	}
	assert calls.size()! == 0
	if _ := calls.run('', 'board', fn () !string {
		assert false
		return ''
	}) {
		assert false
	}
}

fn test_call_memory_released_for_busy_and_quiet_ids() ! {
	h := call_server()!
	defer { h.close() or {} }
	calls := h.thing_calls()!
	mut b := h.instance.thing_activity
	for i in 0 .. 512 { b.begin('busy-${i}', 'board')! }
	assert calls.size()! == 513
	for i in 0 .. 500 {
		calls.run('new-${i}', 'board', fn () !string { return '' })!
	}
	assert calls.size()! == 513
	for i in 0 .. 512 { b.end('busy-${i}', 'board') }
	assert calls.size()! == 0
	for i in 0 .. 10000 {
		calls.run('card-${i % 1000}', 'board', fn () !string { return '' })!
	}
	assert calls.size()! == 0
	assert b.watched.len == 0
}

fn test_call_idle_wait_last_write_cancel_and_restart() ! {
	h := call_server()!
	defer { h.close() or {} }
	calls := h.thing_calls()!
	w := calls.watch('card')!
	mut bg := context.background()
	safe, finish := context.with_timeout(mut bg, 10 * time.second)
	defer { finish() }
	w.idle(safe)!
	started := chan bool{cap: 2}
	release := chan bool{cap: 2}
	a := spawn hold_thing_call_target(calls, started, release)
	b := spawn hold_thing_call_target(calls, started, release)
	_ := <-started
	_ := <-started
	assert w.mark()!.running == 2
	ctx, cancel := context.with_cancel(mut bg)
	stopped := spawn await_idle(w, ctx)
	expect_subscriber(w)!
	cancel()
	was_cancelled := !stopped.wait()
	assert was_cancelled
	assert w.mark()!.running == 2
	waiter := spawn await_idle(w, safe)
	release <- true
	clock := time.new_stopwatch()
	for w.mark()!.running != 1 {
		if clock.elapsed() > 5 * time.second { return error('first writer still active') }
		time.sleep(time.millisecond)
	}
	release <- true
	completed := waiter.wait()
	assert completed
	reply_a := a.wait()!
	assert reply_a == 'done'
	reply_b := b.wait()!
	assert reply_b == 'done'
	assert w.mark()!.running == 0 && w.mark()!.starts == 2
	mut book := h.instance.thing_activity
	book.begin('card', 'board')!
	blocked := spawn await_idle(w, safe)
	expect_subscriber(w)!
	h.crash()!
	interrupted := !blocked.wait()
	assert interrupted
	w.release()
	book.end('card', 'board')
	if _ := calls.size() {
		assert false
	}
	next := h.restart()!
	defer { next.close() or {} }
	assert next.thing_calls()!.size()! == 0
}

@[heap]
struct CleanupHistory {
mut:
	sizes []int
	log   []string
}

fn test_pi_until_quiet_rechecks_a_completed_write_and_cancellation() ! {
	source := call_reference()!
	h := call_server()!
	defer { h.close() or {} }
	calls := h.thing_calls()!
	mut history := &CleanupHistory{}
	mut b := h.instance.thing_activity
	b.begin('card', 'board')!
	mut bg := context.background()
	safe, finish := context.with_timeout(mut bg, 10 * time.second)
	defer { finish() }
	calls.until_quiet('card', safe, fn [calls, mut history, mut b] () ! {
		history.sizes << calls.size()!
		match history.sizes.len {
			1 { b.end('card', 'board') }
			2 { calls.run('card', 'board', fn () !string { return 'brief' })! }
			else { calls.run('other', 'board', fn () !string { return 'unrelated' })! }
		}
	})!
	assert history.sizes == source.rounds
	assert h.count('pi.things.cleanup-reruns')! == source.reruns
	assert calls.size()! == 0
	before, stop := context.with_cancel(mut bg)
	stop()
	if _ := calls.until_quiet('card', before, fn () ! {
		assert false
	}) {
		assert false
	}
	ctx, cancel := context.with_cancel(mut bg)
	if _ := calls.until_quiet('card', ctx, fn [calls, cancel, mut history] () ! {
		history.log << 'first'
		calls.run('card', 'board', fn () !string { return '' })!
		cancel()
	}) {
		assert false
	}
	assert history.log == ['first']
	assert calls.size()! == 0
	if _ := calls.until_quiet('card', safe, fn () ! { return error('not yet') }) {
		assert false
	} else {
		assert err.msg() == 'not yet'
	}
	assert calls.size()! == 0
	println('Matched ${source.marks.len} call marks, ${source.rounds.len} cleanup rounds and ${source.reruns} reruns.')
}

fn test_retirement_covers_owner_callbacks_and_does_not_block_another_target() ! {
	h := call_server()!
	defer { h.close() or {} }
	calls := h.thing_calls()!
	jobs := h.thing_jobs()!
	mut history := &CleanupHistory{}
	hook := thing_hook('card', fn [mut history] (task ThingTask) ! {
		assert task.attempts == 0
		history.log << task.thing
	})!
	cleanup := thing_cleanup(fn [mut history, calls] (task ThingTask) ! {
		history.log << task.owner
		if history.log.len == 5 {
			// A writer starts and ends inside the second cleanup.
			calls.run('card', 'board', fn () !string { return 'written' })!
		}
	})
	jobs.reload('demo.kind', 0, fn [hook] () ![]ThingHook { return [hook] })!
	jobs.reload('demo.records', 0, fn [cleanup] () ![]ThingHook { return [cleanup] })!
	first := jobs.retire('demo.kind', 'card', 'card', owners: ['demo.records'])!
	mut b := h.instance.thing_activity
	b.begin('card', 'board')!
	assert jobs.step()!
	assert calls.size()! == 2
	assert jobs.step()!
	assert !jobs.step()!
	jobs.reload('demo.kind', 1, fn [hook] () ![]ThingHook { return [hook] })!
	assert h.thing_calls()!.size()! == 2
	assert first == jobs.retire('demo.kind', 'card', 'card')!
	jobs.retire('demo.kind', 'card', 'unrelated')!
	assert jobs.step()!
	assert jobs.step()!
	assert !jobs.step()!
	assert history.log == ['card', 'demo.records', 'unrelated']
	assert h.count('pi.things.cleanup-reruns')! == 0
	b.end('card', 'board')
	for _ in 0 .. 5 {
		assert jobs.step()!
	}
	assert !jobs.step()!
	assert jobs.runs()! == 0
	assert history.log == ['card', 'demo.records', 'unrelated', 'card', 'demo.records', 'card',
		'demo.records']
	assert jobs.reports()!.len == 0
	assert calls.size()! == 0
	assert h.count('pi.things.cleanup-reruns')! == 2
	assert h.count('pi.things.retire.attempts')! == 4
}
