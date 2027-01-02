module main

// Offline fixture. The browser may drive the controller with inert data.
// No repository, credentials, network or conversation handle is attached.
import hashish.internal.roomgitpane
import json2
import os

fn main() {
	if os.args.len == 3 {
		run_native_pane_fixture(os.args[1], os.args[2]) or {
			eprintln(err)
			exit(2)
		}
		return
	}
	mut pane := roomgitpane.create()
	for {
		line := os.get_raw_line()
		if line == '' { break }
		if line.len > 8388608 { exit(2) }
		event := json2.decode[roomgitpane.Event](line, strict: true) or {
			eprintln(err)
			exit(2)
		}
		if event.op == 'refresh' && event.key == 'new' { pane = roomgitpane.create() }
		frame := pane.update(event) or {
			eprintln(err)
			exit(2)
		}
		println(json2.encode(frame))
		flush_stdout()
	}
}
