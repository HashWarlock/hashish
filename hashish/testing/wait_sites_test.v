module testing

import context
import json2
import os
import time

struct PiWaitSite {
	frames      []string
	description string
}

struct PiWaitHook {
	action  string
	ran     int
	stops   int
	answer  string
	summary string
	read    bool
}

struct PiWaitSites {
	revision string
	files    map[string]string
	sites    []PiWaitSite
	hooks    []PiWaitHook
}

fn site_fixture() !PiWaitSites {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-wait-sites.json').to_string()
	ref := json2.decode[PiWaitSites](data, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.sites.len == 14 && ref.hooks.len == 6
	return ref
}

fn fixture_site(ref PiWaitSites, frames []string, reads chan bool) WaitSite {
	mut callers := []WaitFrame{}
	for at in frames {
		text := ref.files[at.all_before_last(':')] or { '' }
		callers << WaitFrame{
			at: at
			public_source: fn [text, reads] () string {
				reads <- true
				return text
			}
		}
	}
	return WaitSite{callers: callers}
}

fn test_wait_site_compare_locations() ! {
	ref := site_fixture()!
	for row in ref.sites {
		reads := chan bool{cap: 10}
		site := fixture_site(ref, row.frames, reads)
		assert site.description() == row.description
		assert reads.len <= 3
		if row.description.starts_with('a wait') { assert reads.len == 0 }
	}
}

fn test_wait_site_pinned_late_timeout_settle_and_page_failure() ! {
	ref := site_fixture()!
	for row in ref.hooks {
		c := new_case_waits('release')
		p := new_page_errors(false, '')
		c.use_page(p)!
		if row.action == 'earlier' { p.report('view failed', true) }
		if row.action == 'late' { c.end(false) }
		reads := chan bool{cap: 10}
		calls := chan bool{cap: 1}
		stops := chan bool{cap: 1}
		reports := chan WaitReport{cap: 1}
		mut answer := 'ok'
		c.wait_on_page(fn [row, reads, calls, stops, reports, p, c] (ctx context.Context) ! {
			calls <- true
			assert reads.len == 0
			if row.action == 'settle' { return }
			if row.action == 'crash' {
				p.report('view failed', true)
			} else {
				reports <- c.end(row.action == 'timeout')
			}
			mut handle := ctx
			if handle.err() !is none { stops <- true }
		}, fixture_site(ref, ref.sites[5].frames, reads)) or { answer = err.msg() }
		assert calls.len == row.ran
		assert stops.len == row.stops
		report := if reports.len == 1 { <-reports } else { c.end(true) }
		assert answer == row.answer
		assert report.summary() == row.summary
		assert (reads.len != 0) == row.read
		assert p.state.listeners.len == 0
		assert c.book.slots.len == 0
	}
}

fn test_wait_site_failed_callback_detaches_without_reading_source() ! {
	c := new_case_waits('release')
	p := new_page_errors(false, '')
	c.use_page(p)!
	mut failed := false
	c.wait_on_page(fn (_ context.Context) ! {
		return error('private response')
	}, at: @FILE_LINE, public_source: fn () string { panic('settled source read') }) or {
		assert err.msg() == 'Vroom test page wait failed'
		failed = true
	}
	assert failed && p.state.listeners.len == 0
	assert c.end(true).waits.len == 1
}

fn test_wait_site_public_paths_only() ! {
	bad := fn () string { panic('rejected frame requested source') }
	for at in ['/private/test.v:1', 'C:\\private\\test.v:2', 'a/../private:2', 'a//b.v:2',
		'a/./b.v:1', 'frame\nfake:2', 'a\u0000b:1', 'test.v:0', 'test.v:-1', 'test.v:1:2',
		'test.v:4294967297', 'tests/test.v:2?', 'node_modules/hidden.v:3',
		'src/api/v1/testing/page/x.v:1', 'a'.repeat(513) + ':1'] {
		site := WaitSite{at: at, public_source: bad}
		assert site.description() == 'a wait (its caller not found on the stack)'
	}
	windows := WaitSite{at: 'tests\\pay.v:3'}
	assert windows.description() == 'at tests/pay.v:3: '
	assert wait_source_line('x'.repeat(199) + '🟡', 1) == 'x'.repeat(199)
	assert wait_source_line('Ä 🟡', 1) == 'Ä 🟡'
	assert wait_source_line('x'.repeat(1048577), 1) == ''
	assert wait_source_line('secret\u001b[32m', 1) == ''
	assert wait_source_line([u8(0xff)].bytestr(), 1) == ''
	mut frames := [WaitFrame{at: 'helper.v:7'}]
	c := new_case_waits('immutable')
	c.page_wait_at(at: @FILE_LINE, callers: frames)!
	frames[0] = WaitFrame{at: 'other.v:9'}
	label := c.end(true).waits[0]
	assert label.contains('wait_sites_test.v:')
	assert label.ends_with('from helper.v:7: ')
}

fn test_wait_hooks_reentry_timeout_cleanup_and_reuse() ! {
	h := new_case_hooks()
	if _ := h.current() { assert false }
	if _ := h.before_each('bad', 0) { assert false }
	if _ := h.after_each(no_cleanup) { assert false }
	h.before_each('one', 15 * time.second)!
	old := h.current()!
	w := old.page_wait_at(at: @FILE_LINE)!
	if _ := h.before_each('two', time.second) { assert false }
	mut failed := false
	h.after_each(fn [h] () ! {
		if _ := h.current() { assert false }
		if _ := h.before_each('two', time.second) { assert false }
		if _ := h.after_each(no_cleanup) { assert false }
		return error('sensitive failure')
	}) or {
		if err is WaitFailure {
			assert err.cleanup_failed && !err.timeout
			assert err.report.summary().contains('wait_sites_test.v:')
			assert !err.msg().contains('sensitive')
			failed = true
		}
	}
	assert failed && w.aborted()
	h.before_each('two', 150 * time.millisecond)!
	next := h.current()!
	assert old.page_wait_at(at: @FILE_LINE)!.aborted()
	assert next.active()
	ticket := next.page_wait_at(at: @FILE_LINE)!
	mut ctx := ticket.ctx
	done := ctx.done()
	select {
		_ := <-done {}
		5 * time.second { return error('hook failed to stop pending wait') }
	}
	assert ticket.aborted()
	if _ := h.current() { assert false }
	mut expired := false
	h.after_each(no_cleanup) or {
		if err is WaitFailure {
			assert err.timeout && !err.cleanup_failed
			assert err.report.name == 'two'
			assert err.report.waits.len == 1
			expired = true
		}
	}
	assert expired
	h.before_each('three', 30 * time.second)!
	final_case := h.current()!
	final_case.begin(fn () string { panic('unexpected read of a clean label') })!
	h.after_each(no_cleanup)!
	assert !final_case.active()
}

fn test_wait_site_measurements() ! {
	if os.getenv('HASHISH_TEST_SITES_BENCH') != '1' { return }
	ref := site_fixture()!
	mut sites := []WaitSite{}
	reads := chan bool{cap: 4096}
	for row in ref.sites { sites << fixture_site(ref, row.frames, reads) }
	mut samples := []i64{}
	for round in 0 .. 33 {
		clock := time.new_stopwatch()
		for i, site in sites { assert site.description() == ref.sites[i].description }
		if round >= 3 { samples << clock.elapsed().nanoseconds() }
	}
	println(json2.encode({'site_batch_ns': samples}))
}
