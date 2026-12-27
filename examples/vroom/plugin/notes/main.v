module main

import sdk.worker

// Only the host can grant a call. The worker exposes two compiled methods
// and has no access to a model, a script loader or the host's credentials.
fn notes(method string, service string) !string {
	if service != 'Billing' { return error('Unknown service') }
	return match method {
		'status' { 'Hold' }
		'reason' { 'Waiting for a clean security scan.' }
		else { return error('Unknown method') }
	}
}

fn main() {
	worker.serve(worker.Plugin{
		name:    'ext.notes'
		members: ['status', 'reason']
		invoke:  notes
	}) or { exit(1) }
}
