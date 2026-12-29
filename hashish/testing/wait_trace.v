module testing

import context
import hashish.internal.contracts

$if callstack ? {
	import v.debug
}

// Capture immediately, before a timed-out test has unwound or teardown
// runs on another thread. V emits basenames and 1-based line numbers.
// Do not expose runner paths, read sources or store function names.
fn wait_trace_location(owner string, file string, line i64, depth int, kept int) ?WaitFrame {
	owned := owner.starts_with('main.') || file.ends_with('_test.v') || file.ends_with('.test.v')
	safe := file.ends_with('.v') && !file.contains_any('/\\') && own_wait_file(file)
	if !contracts.wait_trace_frame(owned, safe, line, depth, kept) { return none }
	return WaitFrame{ at: file + ':' + line.str() }
}

fn (site WaitSite) captured() WaitSite {
	$if callstack ? {
		if site.at != '' || site.callers.len > 0 || site.public_source != none { return site }
		// The stack is indexed from the root. Find the end without a
		// linear scan of recursive helpers. Refuse a truncated snapshot.
		mut low := 0
		mut high := 65536
		if _ := debug.callstack(high) { return site }
		for low < high {
			middle := low + (high - low) / 2
			if _ := debug.callstack(middle) {
				low = middle + 1
			} else {
				high = middle
			}
		}
		mut frames := []WaitFrame{cap: 3}
		for depth in 0 .. 32 {
			if depth >= low || frames.len == 3 { break }
			frame := debug.callstack(low - 1 - depth) or { break }
			if location := wait_trace_location(frame.name, frame.file, frame.line, depth, frames.len) {
				frames << location
			}
		}
		return WaitSite{ callers: frames }
	}
	return site
}

// V 396bde5 records package function calls but omits receiver calls.
// Keep these entry points as free functions so the innermost user
// location survives. Explicit sites retain their normal precedence.
pub fn page_wait(c CaseWaits, site WaitSite) !CaseWait {
	return c.page_wait_at(site.captured())!
}

pub fn wait_on_page(c CaseWaits, run fn (context.Context) !, site WaitSite) ! {
	c.wait_on_page(run, site.captured())!
}

pub fn wait_for(b Browser, selector string, predicate fn (BrowserElement) bool, site WaitSite) !BrowserElement {
	return b.wait_for(selector, predicate, site.captured())!
}
