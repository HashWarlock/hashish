module main

import os
import sdk.worker
import time

// Test only. All synchronization files live in the disposable operator
// directory. Neither the parent nor the worker accepts a path over IPC.
fn note(event string) ! {
	mut f := os.open_append('events')!
	defer { f.close() }
	f.writeln(event)!
}

fn begin() ! {
	if os.args.len != 1 || os.getenv('HASHISH_PARENT_TEST') != '' || os.getenv('HASHISH_EXTENSIONS_DIR') != ''
		|| os.getenv('LC_ALL') != 'C' || os.real_path(os.getwd()) != os.real_path(os.dir(os.executable())) {
		return error('Bad worker context')
	}
	note('start')!
	os.write_file('pid', os.getpid().str())!
	if os.exists('startup-error') { return error('synthetic private startup error') }
}

fn close_store() ! { note('store')! }

fn close_host() ! { note('host')! }

fn invoke(method string, value string) !string {
	if method == 'label' { return value + ' v1' }
	if method == 'echo' { return value }
	note('call')!
	match value {
		'wait' {
			os.write_file('received', '1')!
			t := time.new_stopwatch()
			for !os.exists('resume') && t.elapsed() < time.second * 12 {
				time.sleep(time.millisecond)
			}
		}
		'throw' { return error('synthetic private handler error') }
		'exit' { exit(7) }
		'stall' { time.sleep(15 * time.second) }
		'overflow' {
			println('x'.repeat(16000))
			flush_stdout()
		}
		'wrong' {
			println('{"id":"wrong","result":"early"}')
			flush_stdout()
		}
		'diagnostics' {
			eprintln('x'.repeat(85000))
		}
		else {}
	}
	return 'private result'
}

fn main() {
	worker.serve(worker.Plugin{
		name:    'ext.notes'
		members: ['label', 'echo', 'probe']
		start:   begin
		invoke:  invoke
		closers: [close_host, close_store]
	}) or { exit(1) }
}
