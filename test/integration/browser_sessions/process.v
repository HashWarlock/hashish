module main

import hashish.testing
import json2
import os

// Only lifecycle observations and decisions cross this pipe.
fn process_driver(runner bool) ! {
	process := testing.browser_process(runner)
	for {
		line := os.get_raw_line()
		if line.len == 0 { return }
		if line.len > 512 { return error('Oversized browser observation') }
		step := json2.decode[testing.BrowserObservation](line, strict: true)!
		answer := process.observe(step) or { testing.BrowserInstruction{action:'refused'} }
		println(json2.encode(answer))
		flush_stdout()
	}
}
