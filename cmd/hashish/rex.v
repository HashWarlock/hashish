module main

import os

// Rex Program Status Protocol. Only constant records are permitted.
// Keep all request data, server addresses and diagnostics out of terminal
// metadata and leave the normal JSON output on stdout untouched.
fn rex_status(enabled bool, state string) string {
	if !enabled || state !in ['working', 'done', 'error'] { return '' }
	return '\x1b]7501;state=' + state + ':app=vroom\x1b\\'
}

fn rex_enabled(command string) bool {
	return command == 'vroom' && os.getenv('HASHISH_REX_STATUS') == '1'
		&& os.getenv('TERM') != 'dumb' && os.is_atty(2) > 0
}
