module testing

import context
import json2
import os
import time

fn wait_title() string {
	return 'Billing'
}

fn wait_reason(w CaseWait) string {
	if !w.aborted() { return '' }
	return context.cause(w.ctx).msg()
}

fn test_wait_parent_context_and_reentry() ! {
	c := new_case_waits('release')
	mut bg := context.background()
	cancelable, cancel := context.with_cancel_cause(mut bg)
	mut parent := context.with_value(cancelable, context.Key('tenant'), 'billing')
	w := c.within('saved', mut parent)!
	tenant := w.ctx.value(context.Key('tenant')) or { return error('missing parent') }
	assert tenant as string == 'billing'
	assert !w.aborted()
	cancel(error('parent closed'))
	assert wait_reason(w) == 'parent closed'
	ordinary := c.begin(fn [c] () string {
		assert !c.active()
		assert c.end(true).waits.len == 0
		return 'second'
	})!
	ordinary.settle()
	assert c.end(true).waits == ['saved', 'second']
	assert wait_reason(w) == 'parent closed'
	assert wait_reason(ordinary) == 'second: the case ended'
	assert !c.active()
	assert c.end(true).summary() == ''
}

fn wait_for_case(done chan bool, c CaseWaits) !string {
	signal := c.pending(wait_title)!
	mut ctx := signal.ctx
	closed := ctx.done()
	done <- true
	select {
		_ := <-closed {
		}
		5 * time.second {
			return error('case did not cancel')
		}
	}
	return wait_reason(signal)
}

fn test_wait_same_name_concurrent_siblings() ! {
	one := new_case_waits('release')
	two := new_case_waits('release')
	ready := chan bool{cap: 2}
	a := spawn wait_for_case(ready, one)
	b := spawn wait_for_case(ready, two)
	_ := <-ready
	_ := <-ready
	assert one.end(true).waits == ['Billing']
	a_cause := a.wait()!
	assert a_cause == 'Billing: the case ended'
	assert two.active()
	assert two.book.slots.len == 1
	assert two.end(false).summary() == ''
	b_cause := b.wait()!
	assert b_cause == 'Billing: the case ended'
}

fn test_wait_timeout_and_error_redaction() ! {
	cleaned := chan bool{cap: 1}
	mut timed := false
	run_wait_case('billing', 100 * time.millisecond, fn (c CaseWaits) ! {
		c.begin(wait_title)!
		c.eventually(fn () !json2.Any { return error('secret probe value') },
			fn (_ json2.Any) !bool { return true })!
	}, fn [cleaned] () ! { cleaned <- true }) or {
		assert err is WaitFailure
		if err is WaitFailure {
			assert err.timeout && !err.cleanup_failed
			assert !err.report.summary().contains('secret')
			assert err.report.waits[0] == 'Billing'
			timed = true
		}
	}
	assert timed && cleaned.len == 1
	mut failed := false
	run_wait_case('late', 5 * time.second, fn (c CaseWaits) ! {
		c.begin(wait_title)!
	}, fn () ! { return error('secret cleanup value') }) or {
		if err is WaitFailure {
			assert !err.timeout && err.cleanup_failed
			assert err.report.waits == ['Billing']
			assert !err.msg().contains('secret')
			failed = true
		}
	}
	assert failed
	mut bad_body := false
	run_wait_case('failed', 5 * time.second, fn (c CaseWaits) ! {
		c.begin(wait_title)!
		return error('secret')
	}, no_cleanup) or {
		if err is WaitFailure {
			assert !err.timeout && !err.cleanup_failed && err.report.summary() == ''
			assert !err.msg().contains('secret')
			bad_body = true
		}
	}
	assert bad_body
	run_wait_case('passed', 5 * time.second, fn (c CaseWaits) ! {
		c.begin(wait_title)!
	}, no_cleanup)!
}

fn test_wait_unrelated_pages_are_not_retained() ! {
	p := new_page_errors(false, '')
	q := new_page_errors(false, 'known test fixture')
	c := new_case_waits('one')
	d := new_case_waits('two')
	c.use_page(p)!
	c.use_page(p)!
	d.use_page(p)!
	before := c.page_wait(wait_title)!
	c.use_page(q)!
	after := c.page_wait(wait_title)!
	other := d.page_wait(wait_title)!
	q.report('known crash', true)
	assert !before.aborted() && after.aborted() && !other.aborted()
	assert p.state.listeners.len == 2 && q.state.listeners.len == 0
	assert c.end(true).waits.len == 3
	assert !other.aborted() && p.state.listeners.len == 1
	p.report('host error', false)
	assert !other.aborted()
	p.report('crash', true)
	assert other.aborted() && p.state.listeners.len == 0
	assert d.end(true).waits.len == 1
	assert c.book.pages.len == 0 && c.book.slots.len == 0
	c.use_page(p)!
	assert c.book.pages.len == 0 && c.book.slots.len == 0
}

fn test_wait_race_for_one_pending_slot() ! {
	for _ in 0 .. 32 {
		c := new_case_waits('race')
		p := new_page_errors(false, '')
		c.use_page(p)!
		w := c.page_wait(wait_title)!
		a := spawn w.settle()
		b := spawn p.report('crash', true)
		report := c.end(true)
		a.wait()
		b.wait()
		w.settle()
		assert report.waits.len in [1, 2]
		assert ('Billing' in report.waits) == (wait_reason(w) == 'Billing: the case ended')
		assert p.state.listeners.len == 0 && c.book.slots.len == 0
	}
}

fn test_wait_bounds_and_stale_tickets() ! {
	c := new_case_waits('limits')
	old := c.pending(wait_title)!
	old.settle()
	fresh := c.pending(wait_title)!
	old.settle()
	for _ in 0 .. 64 { c.use_page(new_page_errors(false, ''))! }
	if _ := c.use_page(new_page_errors(false, '')) {
		assert false
	}
	assert c.book.pages.len == 64 && c.book.slots.len == 65
	for _ in 65 .. 4096 { c.begin(wait_title)! }
	if _ := c.begin(wait_title) {
		assert false
	}
	assert c.book.slots.len == 4096
	c.end(false)
	assert fresh.aborted() && !old.aborted()
	assert page_line([u8(65), 0xff].bytestr()) == 'A'
	assert page_line('x'.repeat(199) + '🟡') == 'x'.repeat(199)
	assert page_line('🟡'.repeat(101)) == '🟡'.repeat(100)
}

fn test_wait_measurements() ! {
	if os.getenv('HASHISH_TEST_WAITS_BENCH') != '1' { return }
	mut elapsed := map[string][]i64{}
	for operation in ['settle', 'timeout', 'crash'] {
		for i in 0 .. 33 {
			c := new_case_waits('benchmark')
			p := new_page_errors(false, '')
			c.use_page(p)!
			clock := time.new_stopwatch()
			mut pending := []CaseWait{}
			for _ in 0 .. 32 { pending << c.page_wait(wait_title)! }
			if operation == 'settle' {
				for w in pending { w.settle() }
			} else if operation == 'crash' {
				p.report('page failed', true)
			}
			report := c.end(operation == 'timeout')
			ns := clock.elapsed().nanoseconds()
			assert report.waits.len == if operation == 'timeout' { 33 } else { 0 }
			assert pending.all(it.aborted() == (operation != 'settle'))
			assert p.state.listeners.len == 0
			if i >= 3 { elapsed[operation] << ns }
		}
	}
	println(json2.encode(elapsed))
}

struct PiWaitCase {
	failed  bool
	parent  bool
	settle  bool
	summary string
	signals []string
	sibling string
}

struct PiWaitPage {
	expected bool
	when     string
	outcome  string
	summary  string
}

struct PiWaitWarning {
	allowed bool
	message string
	failed  bool
	count   int
	summary string
}

struct PiWaitProbe {
	sequence []string
	answer   string
	summary  string
}

struct PiWaitRef {
	revision string
	cases    []PiWaitCase
	pages    []PiWaitPage
	warnings []PiWaitWarning
	probes   []PiWaitProbe
}

fn test_compare_pinned_case_waits() ! {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-case-waits.json').to_string()
	ref := json2.decode[PiWaitRef](data, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert [ref.cases.len, ref.pages.len, ref.warnings.len, ref.probes.len] == [8, 12, 16, 5]
	for row in ref.cases {
		c := new_case_waits('release')
		mut bg := context.background()
		mut root, cancel := context.with_cancel_cause(mut bg)
		child := c.within('saved', mut root)!
		ticket := c.pending(fn () string { return 'page' })!
		mut text := &ProbeObservation{ last: 'first' }
		named := c.begin(fn [mut text] () string { return text.get() })!
		sibling := new_case_waits('release')
		other := sibling.pending(fn () string { return 'other' })!
		if row.parent { cancel(error('parent closed')) }
		if row.settle {
			ticket.settle()
			ticket.settle()
		}
		text.set('last')
		assert c.end(row.failed).summary() == row.summary
		late := c.pending(fn () string { return 'late' })!
		detached := c.begin(fn () string { return 'detached' })!
		mut signals := [child, ticket, named, late, detached, other].map(wait_reason(it))
		signals << if root.err() is none { '' } else { context.cause(root).msg() }
		assert signals == row.signals
		assert sibling.end(true).summary() == row.sibling
		cancel(none)
	}
	for row in ref.pages {
		c := new_case_waits('release')
		p := new_page_errors(row.expected, '')
		c.use_page(p)!
		c.use_page(p)!
		c.use_page(new_page_errors(false, ''))!
		line := 'view failed\ninternal details'
		if row.when == 'earlier' {
			p.report(line, true)
			p.report(line, true)
		}
		if row.when == 'host' { p.report('host rejected\nprivate', false) }
		ticket := c.page_wait(fn () string { return 'review' })!
		if row.when in ['during', 'later'] { p.report(line, true) }
		ticket.settle()
		if row.when == 'settled' { p.report(line, true) }
		outcome := if ticket.aborted() { wait_reason(ticket) } else { 'ok' }
		assert outcome == row.outcome, row.when
		assert c.end(true).summary() == row.summary, row.when
	}
	for row in ref.warnings {
		c := new_case_waits('release')
		p := new_page_errors(false, if row.allowed { 'fixture' } else { '' })
		c.use_page(p)!
		p.warn(row.message)
		mut failed := false
		p.check_warnings() or { failed = true }
		assert failed == row.failed
		assert p.warnings().len == row.count
		assert c.end(true).summary() == row.summary
	}
	for row in ref.probes {
		c := new_case_waits('release')
		script := chan string{cap: row.sequence.len}
		for value in row.sequence { script <- value }
		script.close()
		answer := c.eventually(fn [script] () !json2.Any {
			value := <-script or { panic('extra probe') }
			if value == 'error' { return ProbeFailure{ label: 'unavailable' } }
			return value
		}, fn (value json2.Any) !bool {
			if value.str() == 'predicate' { return ProbeFailure{ label: 'not checked' } }
			return value.str() == 'ready'
		})!
		assert script.len == 0
		assert answer.str() == row.answer
		assert c.end(true).summary() == row.summary
	}
}
