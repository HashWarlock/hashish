module main

import hashish
import json2

const spec = '{"name":"build.check","version":1,"args":{"type":"string"},"result":{"type":"string"}}'

// The host already approved this local implementation. No bytes from a
// worker process, credentials or private room data enter this example.
fn inspect(out hashish.VroomToolStream) ! {
	out.text('Checking dependencies\n', none)!
	out.text('Tests passed\n'.repeat(512), none)!
	out.bytes('Build passed\nReady\n'.bytes(), hashish.VroomOutputSkip{
		bytes:             64
		newlines:          4
		ends_with_newline: true
	})!
}

fn show(frame hashish.VroomToolFrame) ! {
	if !frame.terminal { return }
	println(frame.text.trim_right('\n'))
	println('Omitted  |  ${frame.dropped_lines} lines  |  ${frame.dropped_bytes} bytes')
}

fn run(work hashish.VroomInvocation) !string {
	limits := hashish.VroomToolLimits{ tail: true, max_bytes: 19, max_lines: 2 }
	frame := work.stream(limits, inspect, show)!
	if !frame.terminal || frame.text != 'Build passed\nReady\n' {
		return error('Unexpected output')
	}
	return '"passed"'
}

fn publish(result json2.Any) ! {
	if result.as_map()['result']!.str() != 'passed' { return error('Build failed') }
}

fn main() {
	job := hashish.open_vroom_job('', 'review', spec)!
	defer { job.close() or {} }
	job.start('"Billing"', none)!
	worker := job.bind(run, publish)
	if !worker.step()! || !worker.step()! || job.metrics()!.active != 0 { panic('Missing review') }
}
