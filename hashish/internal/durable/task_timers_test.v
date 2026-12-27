module durable

import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field }
import time

struct TimerProbe {
mut:
	reports int
	stops   int
	fire    fn () = fn () {}
}

fn timer_probe(mut probe TimerProbe, action string, background bool) TaskTimers {
	return task_timers(TimerHost{
		arm: fn [mut probe, action, background] (fire fn (), delay i64, idle bool) !TimerRegistration {
			assert idle == background
			assert delay >= 0
			probe.fire = fire
			if action == 'fail' { return error('host error') }
			if action == 'decline' { return TimerRegistration{} }
			return TimerRegistration{disarm: fn [mut probe] () { probe.stops++ }}
		}
		report: fn [mut probe] (_ string) { probe.reports++ }
	})
}

fn test_task_timers_match_pi_host_results_and_cancellation() ! {
	suite := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-task-session.json').to_string())!
	rows := field(suite.as_map(), 'timers').as_array()
	assert rows.len == 12
	for i in 0 .. 6 {
		mut probe := &TimerProbe{}
		first := rows[2*i].as_map()
		action := str_field(first, 'action')
		idle := field(first,'background').bool()
		timers := timer_probe(mut probe, action, idle)
		for j in 0 .. 2 {
			row := rows[2*i+j].as_map()
			stop := field(row,'cancel').bool()
			mut remaining := i64(2147483651)
			for ms in field(row,'delays').as_array() {
				assert contracts.timer_slice(remaining) == ms.i64()
				remaining -= ms.i64()
			}
			calls := chan bool{cap: 4}
			fire := fn [calls] () { calls <- true }
			delay := if stop { i64(2147483651) } else { i64(2) }
			mut alarm := ?TaskAlarm(none)
			if idle {
				alarm = timers.background(fire,delay)
			} else {
				alarm = timers.foreground(fire,delay)
			}
			assert probe.reports == field(row,'reports').int()
			assert (alarm != none) == field(row,'armed').bool()
			if a := alarm {
				if stop {
					assert a.cancel()
					assert !a.cancel()
				}
			}
			// A host can race cancellation or retain a declined callback.
			probe.fire()
			probe.fire()
			if field(row,'calls').int() == 1 {
				select {
					_ := <-calls {}
					3 * time.second { assert false, 'Missing foreground wake' }
				}
				if a := alarm { assert !a.cancel() }
			}
			assert calls.len == 0
			assert probe.stops == int(stop && action == 'accept')
		}
	}
}

fn test_task_timer_native_and_inline_host() {
	calls := chan bool{cap: 4}
	fire := fn [calls] () { calls <- true }
	timers := task_timers(TimerHost{})
	first := timers.foreground(fire,-100)
	select {
		_ := <-calls {}
		3 * time.second { assert false }
	}
	assert !first.cancel()
	idle := timers.background(fire,50000) or { panic('Native background alarm missing') }
	assert idle.cancel()
	host := task_timers(TimerHost{
		arm: fn (callback fn (), _ i64, _ bool) !TimerRegistration {
			callback()
			return error('host failed after dispatch')
		}
	})
	second := host.foreground(fire,1)
	assert !second.cancel()
	time.sleep(15 * time.millisecond)
	assert calls.len == 1
	assert contracts.timer_slice(-1) == 0
	assert contracts.timer_slice(max_i64) == 2147483647
}
