module testing

import context
import json2
import os
import time

struct StoredTrace {
	revision string
	cases    []StoredCase
}

struct StoredCase {
	name    string
	kept    []string
	removed []string
}

fn store_dirs(files WorkerFiles, names []string) ! {
	for name in names {
		dir := os.join_path(files.root, name)
		os.mkdir(dir, mode: 0o700)!
		put_source(os.join_path(dir, 'data', 'state.txt'), 'retained')!
	}
}

fn expect_kept(files WorkerFiles, original []string, row StoredCase) ! {
	names := os.ls(files.root)!.sorted()
	assert names == row.kept, row.name
	assert original.filter(it !in names) == row.removed, row.name
	for name in names {
		assert os.read_file(os.join_path(files.root, name, 'data', 'state.txt'))! == 'retained'
	}
}

fn store_attempt(files WorkerFiles, session string, ctx context.Context, complete chan bool) {
	if session == '' {
		files.stored(ctx) or {
			complete <- false
			return
		}
	} else {
		files.remove(session, ctx) or {
			complete <- false
			return
		}
	}
	complete <- true
}

fn store_signal(ch chan bool) !bool {
	select {
		value := <-ch {
			return value
		}
		5 * time.second {
			return error('Worker file operation stalled')
		}
	}
	return false
}

fn store_barrier(at chan bool, proceed chan bool) ! {
	at <- true
	if !store_signal(proceed)! { return error('Synthetic failure') }
}

fn reject_remove(files WorkerFiles, name string, ctx context.Context) ! {
	files.remove(name, ctx) or {
		assert err.msg() == unavailable
		return
	}
	assert false
}

fn store_control_case(index int, row StoredCase) ! {
	mut bg := context.background()
	h := test_server(Options{ plugins: [Plugin{ name: 'pi.runner' }] })!
	defer { h.close() or {} }
	calls := chan string{cap: 8}
	files := h.worker_files(WorkerStops{
		stop:  fn [calls] (session string) ! { calls <- 'stop ' + session }
		drain: fn [calls] (session string) ! { calls <- 'drain ' + session }
	})!
	assert files.stored(bg)!.len == 0
	if index == 0 {
		names := ['kept', 'gone', 'not a session']
		store_dirs(files, names)!
		for bad in ['', '.', '..', 'a/b', '../kept', 'kept/..', 'a\\b', 'a:b', 'KEPT', 'NUL', 'con',
			'COM3', 'x\x00', 'a'.repeat(129)] {
			reject_remove(files, bad, bg)!
		}
		assert calls.len == 0
		assert files.stored(bg)! == ['gone', 'kept']
		files.remove('gone', bg)!
		assert calls.len == 2
		first := <-calls
		last := <-calls
		assert first == 'stop gone' && last == 'drain gone'
		expect_kept(files, names, row)!
	} else {
		store_dirs(files, ['kept'])!
		ctx, cancel := context.with_cancel(mut bg)
		cancel()
		if _ := files.stored(ctx) {
			assert false
		}
		reject_remove(files, 'kept', ctx)!
		assert calls.len == 0
		expect_kept(files, ['kept'], row)!
	}
}

fn store_cancel_case(index int, row StoredCase) ! {
	h := test_server(Options{ plugins: [Plugin{ name: 'pi.runner' }] })!
	defer { h.close() or {} }
	at := chan bool{cap: 1}
	proceed := chan bool{cap: 1}
	complete := chan bool{cap: 1}
	base := h.worker_files(WorkerStops{
		stop:  fn [index, at, proceed] (_ string) ! {
			if index == 3 { store_barrier(at, proceed)! }
		}
		drain: fn [index, at, proceed] (_ string) ! {
			if index == 4 { store_barrier(at, proceed)! }
		}
	})!
	files := WorkerFiles{
		...base
		before_list: fn [index, at, proceed] () ! {
			if index == 2 { store_barrier(at, proceed) or {} }
		}
		after_claim: fn [index, at, proceed] () ! {
			if index >= 5 { store_barrier(at, proceed)! }
		}
	}
	session := match index {
		2 { '' }
		3 { 'a' }
		4 { 'kept' }
		else { 'billing' }
	}
	names := if session == '' { []string{} } else { [session] }
	store_dirs(files, names)!
	mut bg := context.background()
	ctx, cancel := context.with_cancel(mut bg)
	task := spawn store_attempt(files, session, ctx, complete)
	started := store_signal(at)!
	assert started
	cancel()
	if index < 5 {
		result := store_signal(complete)!
		assert !result
		proceed <- true
	} else {
		select {
			_ := <-complete {
				assert false
			}
			20 * time.millisecond {
			}
		}
		proceed <- index == 5
		result := store_signal(complete)!
		assert result == (index == 5)
	}
	task.wait()
	// Drain any abandoned operation before observing the directory again.
	await_file_count(h, 0)!
	expect_kept(base, names, row)!
}

fn test_five_runner_storage_cases_and_both_post_claim_outcomes() ! {
	trace := json2.decode[StoredTrace]($embed_file('@VMODROOT/hashish/testing/testdata/pi-runner-files.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 7
	for index, row in trace.cases {
		if index < 2 {
			store_control_case(index, row)!
		} else {
			store_cancel_case(index, row)!
		}
	}
	println('Matched 5 original Pi storage cases and both results after a late cancellation.')
}

@[heap]
struct StoragePolicy {
mut:
	allow bool = true
	stops int
}

fn test_runner_refuses_replacement_and_revocation_during_drain() ! {
	mut p := &StoragePolicy{}
	h := test_server(Options{
		plugins: [Plugin{
			name:     'pi.runner'
			approved: fn [mut p] () bool {
				return p.allow
			}
		}]
	})!
	defer { h.close() or {} }
	data := h.runtime.dirs.data
	files := h.worker_files(WorkerStops{
		stop:  fn [mut p] (_ string) ! { p.stops++ }
		drain: fn [mut p, data] (name string) ! {
			match name {
				'replace' {
					target := os.join_path(data, 'workers', name)
					os.rename(target, os.join_path(data, 'previous'))!
					os.mkdir(target, mode: 0o700)!
					os.write_file(os.join_path(target, 'replacement.txt'), 'different')!
				}
				'revoke' { p.allow = false }
				'fail' { return error('private storage details') }
				else {}
			}
		}
	})!
	store_dirs(files, ['replace', 'revoke', 'fail'])!
	bg := context.background()
	reject_remove(files, 'replace', bg)!
	assert os.read_file(os.join_path(data, 'previous', 'data', 'state.txt'))! == 'retained'
	assert os.read_file(os.join_path(files.root, 'replace', 'replacement.txt'))! == 'different'
	reject_remove(files, 'fail', bg)!
	reject_remove(files, 'revoke', bg)!
	assert p.stops == 3
	if _ := files.stored(bg) {
		assert false
	}
	reject_remove(files, 'revoke', bg)!
	assert p.stops == 3
	p.allow = true
	assert files.stored(bg)! == ['fail', 'replace', 'revoke']
	$if !windows {
		os.symlink(os.join_path(files.root, 'revoke'), os.join_path(files.root, 'linked'))!
		reject_remove(files, 'linked', bg)!
		assert files.stored(bg)! == ['fail', 'replace', 'revoke']
		assert p.stops == 3
	}
	h.stop()!
	if _ := files.stored(bg) {
		assert false
	}
	reject_remove(files, 'fail', bg)!
}

fn test_worker_files_require_the_selected_runner_and_server() ! {
	plain := test_server(Options{})!
	defer { plain.close() or {} }
	stops := WorkerStops{ stop: fn (_ string) ! {}, drain: fn (_ string) ! {} }
	if _ := plain.worker_files(stops) {
		assert false
	}
	worker := test_plugin(Plugin{ name: 'pi.runner' }, Facet{ kind: 'worker', session: 'a' })!
	defer { worker.close() or {} }
	if _ := worker.worker_files(stops) {
		assert false
	}
}

fn await_file_count(host Host, count int) ! {
	s := host.instance
	watch := time.new_stopwatch()
	for {
		s.gate.lock()
		active := s.file_queue.pending
		empty := s.file_queue.tails.len == 0
		s.gate.unlock()
		if active == count && (count != 0 || empty) { return }
		if watch.elapsed() > 5 * time.second { return error('Unexpected storage activity') }
		time.sleep(time.millisecond)
	}
}

fn test_an_abandoned_stop_orders_the_same_session_and_leaves_others_free() ! {
	h := test_server(Options{ plugins: [Plugin{ name: 'pi.runner' }] })!
	defer { h.close() or {} }
	at := chan bool{cap: 2}
	resume := chan bool{cap: 2}
	files := h.worker_files(WorkerStops{
		stop:  fn [at, resume] (name string) ! {
			if name == 'one' { store_barrier(at, resume)! }
		}
		drain: fn (_ string) ! {}
	})!
	store_dirs(files, ['one', 'two'])!
	mut bg := context.background()
	first := chan bool{cap: 1}
	second := chan bool{cap: 1}
	ctx, cancel := context.with_cancel(mut bg)
	a := spawn store_attempt(files, 'one', ctx, first)
	started := store_signal(at)!
	assert started
	cancel()
	early := store_signal(first)!
	assert !early
	a.wait()
	b := spawn store_attempt(files, 'one', bg, second)
	await_file_count(h, 2)!
	files.remove('two', bg)!
	assert files.stored(bg)! == ['one']
	assert at.len == 0
	resume <- true
	next := store_signal(at)!
	assert next
	resume <- true
	late := store_signal(second)!
	assert late
	b.wait()
	await_file_count(h, 0)!
	assert files.stored(bg)!.len == 0
}

fn test_worker_files_checked_listing_and_removal_latency() ! {
	h := test_server(Options{ plugins: [Plugin{ name: 'pi.runner' }] })!
	defer { h.close() or {} }
	files := h.worker_files(WorkerStops{ stop: fn (_ string) ! {}, drain: fn (_ string) ! {} })!
	names := []string{len: 31, init: 'fixture-' + (index + 100).str()}
	store_dirs(files, names)!
	bg := context.background()
	mut reads := []i64{}
	mut removals := []i64{}
	for i, name in names {
		list := time.new_stopwatch()
		kept := files.stored(bg)!
		read := list.elapsed().nanoseconds()
		assert kept == names[i..]
		timer := time.new_stopwatch()
		files.remove(name, bg)!
		elapsed := timer.elapsed().nanoseconds()
		if i > 0 {
			reads << read
			removals << elapsed
		}
	}
	assert files.stored(bg)!.len == 0
	println(json2.encode({
		'runner_files_read_ns':   reads
		'runner_files_remove_ns': removals
	}))
}

fn test_interrupted_worker_deletion_resumes_only_the_original_directory() ! {
	ctx := context.background()
	h := test_server(Options{ plugins: [Plugin{ name: 'pi.runner' }] })!
	defer { h.close() or {} }
	stops := WorkerStops{ stop: fn (_ string) ! {}, drain: fn (_ string) ! {} }
	base := h.worker_files(stops)!
	files := WorkerFiles{ ...base, after_detach: fn () ! { return error('lost after rename') } }
	store_dirs(files, ['resume', 'conflict', 'swapped', 'keep'])!
	for name in ['resume', 'conflict', 'swapped'] {
		reject_remove(files, name, ctx)!
		assert !os.exists(os.join_path(files.root, name))
	}
	previous := files.target('swapped')!
	path := os.join_path(files.root, retiring_name('swapped', previous.identity))
	os.rename(path, os.join_path(h.runtime.dirs.data, 'retained'))!
	os.mkdir(path, mode: 0o700)!
	store_dirs(base, ['conflict'])!
	next := h.restart()!
	defer { next.close() or {} }
	current := next.worker_files(stops)!
	assert current.stored(ctx)! == ['conflict', 'keep', 'resume']
	current.remove('resume', ctx)!
	assert current.stored(ctx)! == ['conflict','keep']
	reject_remove(current, 'conflict', ctx)!
	reject_remove(current, 'swapped', ctx)!
	assert os.is_dir(path)
	assert os.read_file(os.join_path(current.root, 'conflict', 'data', 'state.txt'))! == 'retained'
	assert os.read_file(os.join_path(next.runtime.dirs.data, 'retained', 'data', 'state.txt'))! == 'retained'
	println('Recovered an interrupted removal after rename. Refused a replacement and a conflicting directory.')
}
