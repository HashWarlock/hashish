module testing

fn test_trace_keeps_explicit_sites_and_unbound_sources_private() {
	assert WaitSite{ at: 'helper.v:3' }.captured().description() == 'at helper.v:3: '
	assert WaitSite{ callers: [WaitFrame{ at: 'caller.v:8' }] }.captured().description() == 'at caller.v:8: '
	assert WaitSite{ public_source: fn () string { panic('must not read') } }.captured().callers.len == 0
}

fn test_auto_caller_boundaries() ! {
	for file in ['src/api/v1/testing/test.v', '/home/private.v', 'C:\\users\\private.v', '../x.v',
		'bad\nname.v', 'x:1.v', 'caller.txt', 'a'.repeat(512) + '.v'] {
		assert wait_trace_location('main.run', file, 1, 0, 0) == none
	}
	assert wait_trace_location('testing.wait_for', 'browser_inspection.v', 1, 0, 0) == none
	assert wait_trace_location('unknown.run', 'helper.v', 1, 0, 0) == none
	assert wait_trace_location('main.run', 'main.v', 0, 0, 0) == none
	assert wait_trace_location('main.run', 'main.v', 2147483648, 0, 0) == none
	assert wait_trace_location('main.run', 'main.v', 1, 32, 0) == none
	assert wait_trace_location('main.run', 'main.v', 1, 0, 3) == none
	frame := wait_trace_location('main.run', 'main.v', 123, 31, 2) or { panic('missing frame') }
	assert frame.at == 'main.v:123'
}
