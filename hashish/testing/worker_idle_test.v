module testing

import json2
import time

struct IdleTrace {
	revision string
	cases    []IdleCase
}

struct IdleCase {
	name  string
	idle  int
	steps []IdleStep
}

struct IdleStep {
	op         string
	now        i64
	delay      int
	closes     int
	references int
	calls      int
	jobs       int
	lingering  int
	busy       i64
	ending     bool
}

@[heap]
struct IdleObserver {
mut:
	stops int
}

fn (mut observer IdleObserver) options(ms int) Facet {
	return Facet{
		kind:    'worker'
		session: 'billing'
		idle_ms: ms
		on_idle: fn [mut observer] () { observer.stops++ }
	}
}

fn idle_example(entered chan bool, resume chan bool) Plugin {
	return Plugin{
		name:   'pi.runner'
		tools:  [Tool{
			name:        'review'
			replay_safe: true
			accept:      fn (args json2.Any) bool { return args is string }
			execute:     fn (_ string, _ json2.Any) !json2.Any { return error('unbound') }
		}]
		worker: fn [entered, resume] (_ Runtime) !WorkerFacet {
			mut actions := map[string]WorkerAction{}
			actions['review'] = fn [entered, resume] (_ string, args json2.Any) !json2.Any {
				match args.str() {
					'wait' {
						entered <- true
						select {
							_ := <-resume {
							}
							15 * time.second {
								return error('No release')
							}
						}
					}
					'touch' {}
					else { return error('private refusal') }
				}
				return {
					'text': json2.Any('complete')
				}
			}
			return WorkerFacet{ actions: actions, close: fn () ! {} }
		}
	}
}

fn wait_for_idle_tool(host Host, completed chan bool) {
	value := host.isolated_tool('review', 'held', json2.Any('wait')) or {
		completed <- false
		return
	}
	completed <- (value.as_map()['text'] or { json2.null }).str() == 'complete'
}

fn check_idle_call(channel chan bool) ! {
	select {
		ok := <-channel {
			assert ok
		}
		15 * time.second {
			return error('Missing worker call')
		}
	}
}

fn replay_worker_activity(trace IdleCase) ! {
	entered := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	completed := chan bool{cap: 1}
	mut observed := &IdleObserver{}
	h := test_plugin(idle_example(entered, resume), observed.options(trace.idle))!
	defer { h.close() or {} }
	mut holds := map[string]WorkerHold{}
	mut last := i64(0)
	for step in trace.steps {
		if step.op != 'tick' {
			assert step.now == last
		}
		match step.op {
			'tick' {
				before := observed.stops
				fired := h.advance_worker(step.now)!
				assert fired == (step.closes > before)
				last = step.now
			}
			'call' {
				spawn wait_for_idle_tool(h, completed)
				check_idle_call(entered)!
			}
			'return' {
				resume <- true
				check_idle_call(completed)!
			}
			'hold' { holds['object'] = h.hold_worker(.reference)! }
			'release' {
				if step.delay != 0 { h.isolated_tool('review', 'touch', json2.Any('touch'))! }
				hold := holds['object']!
				hold.release(step.delay)!
			}
			'job' { holds['job'] = h.hold_worker(.job)! }
			'finish' { holds['job']!.release(0)! }
			'busy' { holds['busy'] = h.hold_worker(.busy)! }
			'clear' { holds['busy']!.release(0)! }
			'end' { h.end_worker()! }
			else { return error('Unexpected runner action') }
		}
		a := h.worker_activity()!
		assert observed.stops == step.closes, trace.name
		assert a.references == step.references && a.calls == step.calls
		assert a.jobs == step.jobs && a.lingering == step.lingering
		assert a.busy == step.busy && a.ending == step.ending
	}
	h.close()!
	if _ := h.advance_worker(last + 100000) {
		assert false
	}
	assert observed.stops == trace.steps.last().closes
}

fn test_replay_runner_idle_activity_and_cleanup() ! {
	trace := json2.decode[IdleTrace]($embed_file('@VMODROOT/hashish/testing/testdata/pi-runner-idle.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 4
	mut n := 0
	for item in trace.cases {
		replay_worker_activity(item)!
		n += item.steps.len
	}
	assert n == 28
	println('Matched both Pi runner worker tests and two additional traces across 28 activity checks.')
}

fn reject_release(handle WorkerHold, delay int) ! {
	handle.release(delay) or {
		assert err.msg() == unavailable
		return
	}
	assert false
}

fn test_worker_idle_clock_lease_and_call_failures() ! {
	mut observer := &IdleObserver{}
	plugin := idle_example(chan bool{cap: 1}, chan bool{cap: 1})
	h := test_plugin(plugin, observer.options(5))!
	defer { h.close() or {} }
	assert !h.advance_worker(4)!
	if _ := h.advance_worker(3) {
		assert false
	}
	assert h.advance_worker(5)!
	assert !h.advance_worker(5)!
	if _ := h.isolated_tool('review', 'invalid', json2.null) {
		assert false
	}
	assert h.worker_activity()!.calls == 0
	if _ := h.isolated_tool('review', 'failed', json2.Any('fail')) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
	assert h.worker_activity()!.calls == 0
	assert !h.advance_worker(9)!
	assert h.advance_worker(10)!
	job := h.hold_worker(.job)!
	reject_release(job, 5)!
	assert h.worker_activity()!.jobs == 1
	obj := h.hold_worker(.reference)!
	reject_release(obj, -1)!
	obj.release(10)!
	reject_release(obj, 0)!
	job.release(0)!
	reject_release(job, 0)!
	assert !h.advance_worker(19)!
	assert h.worker_activity()!.lingering == 1
	assert !h.advance_worker(20)!
	assert h.worker_activity()!.lingering == 0
	assert !h.advance_worker(24)!
	assert h.advance_worker(25)!
	job2 := h.hold_worker(.job)!
	h.end_worker()!
	job2.release(0)!
	if _ := h.hold_worker(.job) {
		assert false
	}
	if _ := h.isolated_tool('review', 'next', json2.Any('touch')) {
		assert false
	}
	assert !h.advance_worker(max_i64)!
	assert observer.stops == 3
}

fn test_worker_declared_busy_and_unconfigured_timers() ! {
	mut observer := &IdleObserver{}
	opts := observer.options(1)
	if _ := test_plugin(Plugin{ name: 'plain' }, Facet{ kind: 'server', on_idle: opts.on_idle }) {
		assert false
	}
	plain := test_plugin(Plugin{ name: 'plain' }, Facet{ kind: 'worker', session: 's' })!
	defer { plain.close() or {} }
	if _ := plain.advance_worker(10) {
		assert false
	}
	if _ := plain.hold_worker(.busy) {
		assert false
	}
	plugin := Plugin{
		name:         'pi.runner'
		declarations: [Declaration{ kind: .worker_busy, items: [Item{ count: 2 }] }]
	}
	h := test_plugin(plugin, opts)!
	defer { h.close() or {} }
	assert h.worker_activity()!.busy == h.registry(.worker_busy)!.busy
	assert h.worker_activity()!.busy == 2
	assert !h.advance_worker(100000)!
	assert observer.stops == 0
}

fn test_activity_capacity_high_timestamps_and_stale_handles() ! {
	mut observer := &IdleObserver{}
	h := test_plugin(Plugin{ name: 'pi.runner' }, observer.options(5))!
	defer { h.close() or {} }
	mut holds := []WorkerHold{}
	for _ in 0 .. 256 { holds << h.hold_worker(.reference)! }
	if _ := h.hold_worker(.busy) {
		assert false
	}
	assert !h.advance_worker(max_i64 - 10)!
	for hold in holds { hold.release(0)! }
	other := h.hold_worker(.reference)!
	reject_release(holds.first(), 0)!
	assert h.worker_activity()!.references == 1
	other.release(5)!
	assert !h.advance_worker(max_i64 - 5)!
	assert h.advance_worker(max_i64)!
	assert !h.advance_worker(max_i64)!
	assert observer.stops == 1
	h.close()!
	reject_release(other, 0)!
}

fn test_reentrant_idle_callback_and_repeated_activity() ! {
	// A host callback may re-enter the worker to begin its end. A
	// duplicate tick or a future tick must not deliver a second stop.
	owner := chan Host{cap: 1}
	ended := chan bool{cap: 1}
	h := test_plugin(Plugin{ name: 'pi.runner' }, Facet{
		kind:    'worker'
		session: 'billing'
		idle_ms: 1
		on_idle: fn [owner, ended] () {
			host := <-owner
			host.end_worker() or {
				ended <- false
				return
			}
			ended <- true
		}
	})!
	defer { h.close() or {} }
	owner <- h
	fired := h.advance_worker(1)!
	assert fired
	check_idle_call(ended)!
	assert h.worker_activity()!.ending
	assert !h.advance_worker(1)!
	assert !h.advance_worker(100)!
	mut observer := &IdleObserver{}
	fast := test_plugin(Plugin{ name: 'pi.runner' }, observer.options(1))!
	defer { fast.close() or {} }
	mut samples := []i64{}
	for batch in 0 .. 31 {
		clock := time.new_stopwatch()
		for i in 0 .. 100 {
			now := i64(batch * 100 + i) * 2
			hold := fast.hold_worker(.reference)!
			hold.release(1)!
			expiry := fast.advance_worker(now + 1)!
			stopped := fast.advance_worker(now + 2)!
			repeat := fast.advance_worker(now + 2)!
			assert !expiry && stopped && !repeat
		}
		elapsed := clock.elapsed().nanoseconds()
		if batch > 0 { samples << elapsed }
	}
	assert observer.stops == 3100
	println(json2.encode({
		'worker_idle_100_ns': samples
	}))
}
