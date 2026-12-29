module main

fn test_exact_release_output() {
	lf := 'quality ready\nsecurity ready\n'
	crlf := lf.replace('\n', '\r\n')
	assert release_ready(0, lf)
	assert release_ready(0, crlf)
	assert !release_ready(1, lf)
	assert !release_ready(-1, crlf)
	for invalid in ['', 'quality ready\n', 'quality ready\nsecurity blocked\n',
		'quality ready\nquality ready\n', 'security ready\nquality ready\n', lf + 'extra\n'] {
		assert !release_ready(0, invalid)
	}
}

// Launch and drain the actual child, then revoke Work and check that a
// second launch fails. The public example suite also checks the transcript.
fn test_release_check_with_private_environment() ! {
	run_example()!
}
