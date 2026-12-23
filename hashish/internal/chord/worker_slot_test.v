module chord

fn slot_event(mut slot WorkerSlot, id u64, kind WorkerEventKind, at_ms i64) !WorkerAction {
	return slot.advance(WorkerEvent{ kind: kind, incarnation: id, at_ms: at_ms })
}

fn slot_running(mut slot WorkerSlot, id u64, now i64) ! {
	assert slot_event(mut slot, id, .start, now)! == .none
	assert slot_event(mut slot, id, .started, now)! == .none
	assert slot.status() == .starting
	assert slot_event(mut slot, id, .ready, now)! == .none
	assert slot.status() == .running
}

fn slot_denied(mut slot WorkerSlot, id u64, kind WorkerEventKind, now i64) {
	if _ := slot_event(mut slot, id, kind, now) {
		assert false, 'Unexpected worker transition: ' + kind.str()
	}
}

fn test_worker_slot_start_deadline_ends_at_connection_before_ready() ! {
	mut slot := WorkerSlot{}
	slot_denied(mut slot, 0, .start, 0)
	slot_denied(mut slot, 1, .start, -1)
	slot_event(mut slot, 1, .start, 10)!
	slot_denied(mut slot, 1, .ready, 11)
	assert slot_event(mut slot, 1, .tick, 60009)! == .none
	assert slot_event(mut slot, 1, .tick, 60010)! == .kill
	assert slot_event(mut slot, 1, .tick, 60011)! == .none
	slot_denied(mut slot, 1, .started, 60012)
	slot_event(mut slot, 1, .exited, 60012)!
	assert slot.status() == .starting && slot.awaiting_settlement()
	assert slot_event(mut slot, 1, .settled, 60013)! == .failed
	slot_denied(mut slot, 2, .start, 60014)
	assert slot_event(mut slot, 1, .retry, 60014)! == .recover
	slot_event(mut slot, 2, .start, 60015)!
	slot_event(mut slot, 2, .started, 60016)!
	assert slot_event(mut slot, 2, .tick, 999999)! == .none
	assert slot.status() == .starting
	slot_event(mut slot, 2, .ready, 1000000)!
	assert slot.status() == .running
}

fn test_worker_slot_exit_waits_for_commits_and_stale_events_never_change_a_successor() ! {
	mut slot := WorkerSlot{}
	slot_running(mut slot, 8, 10)!
	slot_denied(mut slot, 8, .tick, 9)
	slot_denied(mut slot, 8, .settled, 10)
	assert slot.advance(WorkerEvent{ kind: .exited, incarnation: 8, at_ms: 11, exit_code: 1 })! == .none
	assert slot.status() == .running && slot.awaiting_settlement()
	for kind in [WorkerEventKind.ready, .exited, .idle, .fatal, .retry] {
		slot_denied(mut slot, 8, kind, 1000)
	}
	slot_denied(mut slot, 9, .start, 1000)
	slot_denied(mut slot, 7, .settled, 1000)
	assert slot_event(mut slot, 8, .rollout, 12)! == .wait_turn
	assert slot_event(mut slot, 8, .tick, 13)! == .none
	assert slot_event(mut slot, 8, .settled, 14)! == .failed
	assert slot.status() == .failed && !slot.awaiting_settlement()
	assert slot_event(mut slot, 8, .rollout, 15)! == .recover
	slot_denied(mut slot, 8, .start, 16)
	slot_running(mut slot, 9, 16)!
	for kind in [WorkerEventKind.stop, .fatal, .idle, .link_lost, .exited, .settled, .start] {
		slot_denied(mut slot, 8, kind, 1000)
	}
	assert slot_event(mut slot, 9, .tick, 17)! == .none
	assert slot.status() == .running
}

fn test_worker_slot_idle_busy_grace_and_requested_exit() ! {
	mut slot := WorkerSlot{ idle_ms: 100 }
	slot_running(mut slot, 1, 0)!
	assert slot_event(mut slot, 1, .tick, 1000)! == .none
	slot.advance(WorkerEvent{ kind: .idle, incarnation: 1, idle: true, at_ms: 1001 })!
	slot_event(mut slot, 1, .idle, 1100)! // busy before deadline
	assert slot_event(mut slot, 1, .tick, 1101)! == .none
	slot.advance(WorkerEvent{ kind: .idle, incarnation: 1, idle: true, at_ms: 1200 })!
	slot.advance(WorkerEvent{ kind: .idle, incarnation: 1, idle: true, at_ms: 1250 })!
	assert !slot.idle_due(1299) && slot.idle_due(1300)
	assert slot_event(mut slot, 1, .tick, 1299)! == .none
	assert slot_event(mut slot, 1, .tick, 1300)! == .shutdown
	assert !slot.idle_due(1300)
	assert slot.status() == .stopping
	assert slot_event(mut slot, 1, .stop, 1301)! == .none
	assert slot_event(mut slot, 1, .link_closed, 1302)! == .none
	assert slot_event(mut slot, 1, .tick, 6299)! == .none
	assert slot_event(mut slot, 1, .tick, 6300)! == .kill
	assert slot_event(mut slot, 1, .tick, 6301)! == .none
	slot.advance(WorkerEvent{ kind: .exited, incarnation: 1, at_ms: 6302, exit_code: 137 })!
	assert slot.status() == .stopping
	assert slot_event(mut slot, 1, .settled, 6303)! == .stopped
	assert slot.status() == .empty
	// A stop confirmed during start also counts as clean.
	slot_event(mut slot, 2, .start, 6400)!
	assert slot_event(mut slot, 2, .stop, 6401)! == .shutdown
	slot_event(mut slot, 2, .exited, 6402)!
	assert slot_event(mut slot, 2, .settled, 6403)! == .stopped
}

fn test_worker_slot_final_scan_cancels_idle_stop_without_overflowing_the_clock() ! {
	mut slot := WorkerSlot{}
	slot_event(mut slot, 1, .start, 0)!
	slot_event(mut slot, 1, .started, 0)!
	slot.advance(WorkerEvent{ kind: .ready, incarnation: 1, idle: true, at_ms: 2 })!
	assert !slot.idle_due(300001) && slot.idle_due(300002)
	// Work arrived during the driver's last check at the exact deadline.
	slot_event(mut slot, 1, .idle, 300002)!
	assert !slot.idle_due(300002) && slot_event(mut slot, 1, .tick, 300002)! == .none
	slot.advance(WorkerEvent{ kind: .idle, incarnation: 1, idle: true, at_ms: max_i64 - 10 })!
	assert !slot.idle_due(max_i64)
	assert slot_event(mut slot, 1, .tick, max_i64)! == .none
	assert slot_event(mut slot, 1, .stop, max_i64)! == .shutdown
	assert slot_event(mut slot, 1, .tick, max_i64)! == .none
}

fn test_worker_slot_recovery_window_starts_after_exit_publishes_and_survives_clean_stop() ! {
	for gap in [59999, 60000] {
		mut slot := WorkerSlot{}
		slot_running(mut slot, 1, 0)!
		assert slot_event(mut slot, 1, .link_lost, 10)! == .shutdown
		assert slot_event(mut slot, 1, .tick, 5010)! == .kill
		slot.advance(WorkerEvent{ kind: .exited, incarnation: 1, at_ms: 5010, exit_code: 137 })!
		assert slot_event(mut slot, 1, .settled, 20000)! == .recover
		slot_running(mut slot, 2, 20001)!
		slot_event(mut slot, 2, .stop, 20002)!
		slot_event(mut slot, 2, .exited, 20003)!
		assert slot_event(mut slot, 2, .settled, 20004)! == .stopped
		slot_running(mut slot, 3, 20005)!
		// An unsolicited exit 0 is also a lost link, even without a close message.
		slot_event(mut slot, 3, .exited, 20006)!
		action := slot_event(mut slot, 3, .settled, 20000 + gap)!
		if gap < 60000 {
			assert action == .failed && slot.status() == .failed
		} else {
			assert action == .recover && slot.status() == .empty
		}
	}
}

fn test_worker_slot_disconnect_is_distinct_from_heartbeat_and_crash() ! {
	for reason in ['hung', 'crash', 'stopped', 'fatal'] {
		mut slot := WorkerSlot{}
		slot_running(mut slot, 1, 0)!
		assert slot_event(mut slot, 1, .link_closed, 1)! == .none
		assert slot_event(mut slot, 1, .tick, 5000)! == .none
		expected := match reason {
			'hung' {
				assert slot_event(mut slot, 1, .tick, 5001)! == .kill
				WorkerAction.recover
			}
			'stopped' {
				assert slot_event(mut slot, 1, .stop, 5000)! == .shutdown
				assert slot_event(mut slot, 1, .tick, 5001)! == .none
				WorkerAction.stopped
			}
			'fatal' {
				assert slot_event(mut slot, 1, .fatal, 5000)! == .kill
				WorkerAction.failed
			}
			else { WorkerAction.failed }
		}
		slot.advance(WorkerEvent{ kind: .exited, incarnation: 1, at_ms: 5001, exit_code: 1 })!
		assert slot_event(mut slot, 1, .settled, 5001)! == expected
	}
	for lost in [false, true] {
		mut slot := WorkerSlot{}
		slot_event(mut slot, 1, .start, 1)!
		slot_event(mut slot, 1, .started, 2)!
		if lost {
			assert slot_event(mut slot, 1, .link_lost, 3)! == .shutdown
		}
		slot_event(mut slot, 1, .exited, 4)!
		assert slot_event(mut slot, 1, .settled, 5)! == .failed
	}
}

fn test_worker_slot_rollout_before_ready_and_serial_reloads_use_actual_reports() ! {
	mut slot := WorkerSlot{}
	first := WorkerScript{ name: 'notes', digest: 'abc', dir: '/blue/notes' }
	moved := WorkerScript{ ...first, dir: '/green/notes' }
	broken := WorkerScript{ name: 'calendar', failed_id: 8 }
	built_again := WorkerScript{ ...broken, failed_id: 9 }
	slot.advance(WorkerEvent{ kind: .start, incarnation: 1, scripts: [first, broken] })!
	desired := WorkerEvent{ kind: .rollout, incarnation: 1, scripts: [first, broken] }
	assert slot.advance(desired)! == .none
	assert slot.advance(WorkerEvent{ ...desired, scripts: [first, built_again] })! == .reload
	assert slot.advance(desired)! == .wait_turn
	slot_event(mut slot, 1, .started, 0)!
	mut runs := start_set_of([first]).scripts.clone()
	slot.advance(WorkerEvent{ kind: .ready, incarnation: 1, runs: runs })!
	assert slot.advance(desired)! == .wait_turn
	slot.advance(WorkerEvent{ kind: .reloaded, incarnation: 1, runs: runs })!
	runs.clear()
	old_set := WorkerEvent{ ...desired, scripts: [first] }
	new_set := WorkerEvent{ ...desired, scripts: [moved] }
	assert slot.advance(old_set)! == .none
	// A failed build omitted by the running child ships again on each turn.
	assert slot.advance(desired)! == .reload
	slot.advance(WorkerEvent{ kind: .reload_failed, incarnation: 1, runs: start_set_of([first]).scripts })!
	assert slot.advance(old_set)! == .none
	assert slot.advance(new_set)! == .reload
	assert slot.advance(old_set)! == .wait_turn
	// The queued return to the old set now needs shipping.
	slot.advance(WorkerEvent{ kind: .reloaded, incarnation: 1, runs: start_set_of([moved]).scripts })!
	assert slot.advance(old_set)! == .reload
	slot_event(mut slot, 1, .link_closed, 1)!
	slot_denied(mut slot, 1, .reloaded, 2)
	assert slot.advance(WorkerEvent{ ...desired, at_ms: 2 })! == .none
}
