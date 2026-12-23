module main

fn test_rex_signals_are_optional_and_do_not_use_payload_text() {
	assert !rex_enabled('login')
	assert !rex_enabled('harness-mcp')
	assert rex_status(false, 'working') == ''
	assert rex_status(true, 'working') == '\x1b]7501;state=working:app=vroom\x1b\\'
	assert rex_status(true, 'done') == '\x1b]7501;state=done:app=vroom\x1b\\'
	assert rex_status(true, 'error') == '\x1b]7501;state=error:app=vroom\x1b\\'
	assert rex_status(true, 'done:msg=untrusted') == ''
	assert rex_status(true, 'error\x07') == ''
}
