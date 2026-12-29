module main

import hashish.testing
import json2
import time

// The request and reply are synthetic. The worker actually reopens the
// Durable store, and the probe observes its generation from another thread.
fn review(c testing.CaseWaits) ! {
	server := testing.test_server(testing.Options{ plugins: [testing.test_model_provider()] })!
	defer { server.close() or { panic(err) } }
	h := testing.test_harness(server, testing.HarnessOptions{})!
	h.respond(['Ready for owner review.'])!
	h.submit('billing-release', 'Can Billing ship?')!
	println('Billing  |  Review saved.')
	pending := spawn h.restart()
	generation := c.eventually(fn [h] () !json2.Any {
		return h.generation()
	}, fn (value json2.Any) !bool {
		return value.int() > 1
	}) or {
		pending.wait()!
		return err
	}
	pending.wait()!
	println('Worker   |  Generation ' + generation.str() + ' restored.')
	println('Billing  |  ' + h.settle('billing-release')!)
}

fn main() {
	testing.run_wait_case('Billing release', 30 * time.second, review, fn () ! {}) or {
		if err is testing.WaitFailure && err.report.waits.len > 0 {
			eprintln(err.report.summary())
		}
		panic(err)
	}
}
