module chord

import time

fn test_progress_charges_written_size_and_minimum_from_start() ? {
	mut plan := ProgressSchedule{ min_interval: 100 * time.millisecond }
	assert plan.poll(0) == none
	plan.mark()
	assert plan.poll(0)? == 0
	plan.mark()
	plan.mark()
	assert plan.poll(250 * time.millisecond) == none
	plan.finish(50 * 1024)
	assert plan.poll(499 * time.millisecond)? == time.millisecond
	assert plan.poll(500 * time.millisecond)? == 0
	plan.finish(10)
	assert plan.poll(510 * time.millisecond) == none
	plan.mark()
	assert plan.poll(599 * time.millisecond)? == time.millisecond
	assert plan.poll(600 * time.millisecond)? == 0
	plan.mark()
	// The write itself took longer than the interval.
	assert plan.poll(2 * time.second) == none
	plan.finish(10)
	assert plan.poll(2 * time.second)? == 0
}

fn test_progress_rechecks_an_early_timer_and_disarms_when_stopped() ? {
	mut plan := ProgressSchedule{ min_interval: 100 * time.millisecond }
	plan.mark()
	assert plan.poll(time.second)? == 0
	plan.finish(10)
	plan.mark()
	assert plan.poll(1040 * time.millisecond)? == 60 * time.millisecond
	assert plan.poll(1080 * time.millisecond)? == 20 * time.millisecond
	assert plan.poll(1100 * time.millisecond)? == 0
	plan.finish(0)
	plan.mark()
	assert plan.poll(1100 * time.millisecond)? == 100 * time.millisecond
	plan.stop()
	plan.mark()
	assert plan.poll(1200 * time.millisecond) == none
}

fn test_progress_custom_minimum_and_fractional_cost() ? {
	mut plan := ProgressSchedule{ min_interval: 500 * time.millisecond }
	plan.mark()
	assert plan.poll(0)? == 0
	plan.finish(10)
	plan.mark()
	assert plan.poll(499 * time.millisecond)? == time.millisecond
	assert plan.poll(500 * time.millisecond)? == 0
	mut paced := ProgressSchedule{}
	paced.mark()
	assert paced.poll(0)? == 0
	paced.finish(1)
	paced.mark()
	assert paced.poll(9765 * time.nanosecond)? == time.nanosecond
	assert paced.poll(9766 * time.nanosecond)? == 0
	paced.finish(max_int)
	paced.mark()
	assert paced.poll(time.hour)? > 4 * time.hour
}

fn test_progress_coalesces_while_one_asynchronous_commit_is_in_flight() ! {
	started := chan bool{}
	release := chan bool{}
	mut progress := new_progress(fn [started, release] () !int {
		started <- true
		_ := <-release
		return 0
	}, fn (_ IError) {}, 0)
	first := progress.mark_and_wait()
	second := progress.mark_and_wait()
	progress.mark()
	third := progress.mark_and_wait()
	_ := <-started
	assert !first.done.closed
	release <- true
	first.wait()!
	_ := <-started
	assert !second.done.closed && !third.done.closed
	release <- true
	second.wait()!
	third.wait()!
	assert progress.stop().len == 0
}

fn test_progress_failed_commit_rejects_only_its_own_waiters() ! {
	outcomes := chan int{}
	errors := chan IError{cap: 2}
	mut progress := new_progress(fn [outcomes] () !int {
		size := <-outcomes
		if size < 0 {
			return error_with_code('commit failed', 41)
		}
		return size
	}, fn [errors] (failure IError) {
		errors <- failure
	}, 0)
	first := progress.mark_and_wait()
	second := progress.mark_and_wait()
	outcomes <- -1
	mut failed := false
	first.wait() or {
		failed = true
		assert err.msg() == 'commit failed'
		assert err.code() == 41
	}
	assert failed
	report := <-errors
	assert report.code() == 41
	assert !second.done.closed
	outcomes <- 4
	second.wait()!
	assert progress.stop().len == 0
	assert errors.len == 0
}

fn test_progress_stop_waits_for_write_and_returns_only_uncovered_waiters() ! {
	release := chan bool{}
	mut progress := new_progress(fn [release] () !int {
		_ := <-release
		return 0
	}, fn (_ IError) {}, 0)
	first := progress.mark_and_wait()
	second := progress.mark_and_wait()
	stopping := spawn progress.stop()
	_ := <-progress.cancel or { false }
	assert !first.done.closed
	release <- true
	mut final := stopping.wait()
	first.wait()!
	assert final.len == 1
	assert !second.done.closed
	final[0].resolve()
	second.wait()!
	assert progress.stop().len == 0
}

fn test_progress_real_timer_wakes_and_long_timer_can_be_cancelled() ! {
	clock := time.new_stopwatch()
	mut timer := new_progress(fn () !int {
		return 0
	}, fn (_ IError) {}, 2 * time.millisecond)
	timer.mark_and_wait().wait()!
	timer.mark_and_wait().wait()!
	assert clock.elapsed() >= 2 * time.millisecond
	assert timer.stop().len == 0

	mut progress := new_progress(fn () !int {
		return 0
	}, fn (_ IError) {}, 30 * time.second)
	progress.mark_and_wait().wait()!
	other := progress.mark_and_wait()
	mut final := progress.stop()
	assert final.len == 1
	assert progress.stop().len == 0
	final[0].reject(error('final commit failed'))
	final[0].resolve()
	other.wait() or {
		assert err.msg() == 'final commit failed'
		return
	}
	assert false, 'waiter missed the final failure'
}

fn test_progress_double_stop_while_idle_and_late_marks() {
	mut progress := new_progress(fn () !int {
		panic('a stopped progress writer must stay idle')
	}, fn (_ IError) {}, 0)
	assert progress.stop().len == 0
	progress.mark()
	assert progress.stop().len == 0
	progress.mark_and_wait().wait() or {
		assert err.msg() == 'Progress stopped'
		return
	}
	assert false, 'a late mark must not wait forever'
}
