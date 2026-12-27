module main

// One state counter per process. It changes only inside an actual handler.
import os
import sdk.worker

fn run() ! {
	version := $if next_plugin ? { 'v2' } $else { 'v1' }
	action := $if next_plugin ? { 'details' } $else { 'legacy' }
	sequence := chan int{cap: 1}
	sequence <- 0
	invoke := fn [version, action, sequence] (method string, value string) !string {
		if method == 'check' && value == 'exit-during-check' { exit(23) }
		if value != 'billing' { return error('Bad product') }
		return match method {
			'version' { version }
			'process' { os.getpid().str() }
			'check' {
				n := <-sequence
				sequence <- n + 1
				version + '/' + (n + 1).str()
			}
			else {
				if method != action { return error('Bad member') }
				action
			}
		}
	}
	worker.serve(worker.Plugin{
		name:    'ext.release'
		members: ['version', 'process', 'check', action]
		invoke:  invoke
	})!
}

fn main() {
	run() or { exit(1) }
}
