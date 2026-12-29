module main

import context
import hashish.testing
import json2

fn trace_nearest(c testing.CaseWaits) ! {
	testing.page_wait(c)!
}

fn trace_middle(c testing.CaseWaits) ! {
	trace_nearest(c)!
}

fn trace_outer(c testing.CaseWaits) ! {
	trace_middle(c)!
}

fn trace_worker() string {
	c := testing.new_case_waits('worker')
	trace_outer(c) or { return 'failed' }
	return c.end(true).waits[0]
}

struct TraceExpected {
	revision    string
	description string
}

fn test_automatic_wait_trace_matches_pi() ! {
	c := testing.new_case_waits('fixture')
	trace_outer(c)!
	report := c.end(true)
	assert report.waits.len == 1
	where := report.waits[0]
	$if callstack ? {
		fixture := $embed_file('../../../hashish/testing/testdata/pi-wait-trace.json').to_string()
		ref := json2.decode[TraceExpected](fixture, strict: true)!
		assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
		println(where)
		assert where == ref.description
	} $else {
		assert where == 'a wait (its caller not found on the stack)'
	}
	a := spawn trace_worker()
	b := spawn trace_worker()
	first := a.wait()
	second := b.wait()
	assert first == where && second == where
}

fn test_cooperative_wait_records_its_caller_before_cancel() ! {
	c := testing.new_case_waits('cancel')
	reports := chan testing.WaitReport{cap: 1}
	testing.wait_on_page(c, fn [c, reports] (_ context.Context) ! {
		reports <- c.end(true)
	}) or {}
	report := <-reports
	assert report.waits.len == 1
	$if callstack ? {
		assert report.waits[0] == 'at wait_trace_test.v:55: '
	}
}

fn test_explicit_override_and_normal_settlement() ! {
	c := testing.new_case_waits('explicit')
	ticket := testing.page_wait(c, at: 'example.v:23')!
	report := c.end(true)
	assert ticket.aborted()
	assert report.waits == ['at example.v:23: ']
	other := testing.new_case_waits('normal')
	ready := testing.page_wait(other)!
	ready.settle()
	assert other.end(true).waits.len == 0
}

fn browser_reply(req testing.BrowserRequest) !testing.BrowserReply {
	body := if req.action == 'element' {
		json2.encode(testing.BrowserElement{true, true, false, false, 'private text', 'personal data'})
	} else {
		''
	}
	return testing.BrowserReply{ page: req.page, sequence: req.sequence, ok: true, text: body }
}

fn test_browser_wait_keeps_the_test_location_private_from_the_driver() ! {
	c := testing.new_case_waits('browser')
	page := testing.start_browser(c, testing.new_page_errors(false, ''), testing.Viewport{}, browser_reply)!
	defer { page.close() or {} }
	reports := chan testing.WaitReport{cap: 1}
	if _ := testing.wait_for(page, '#secret', fn [c, reports] (_ testing.BrowserElement) bool {
		reports <- c.end(true)
		return true
	}) {
		assert false
	}
	assert reports.len == 1
	report := <-reports
	assert report.waits.len == 2
	assert report.waits[0] == 'pageStandIns: the page reported no error'
	assert !report.summary().contains('private text')
	assert !report.summary().contains('personal data')
	assert !report.summary().contains('#secret')
	$if callstack ? {
		assert report.waits[1] == 'at wait_trace_test.v:91: '
	} $else {
		assert report.waits[1] == 'Browser element'
	}
}
