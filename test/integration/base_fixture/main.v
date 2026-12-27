module main

import sdk.worker

fn version(method string, value string) !string {
	if method != 'version' || value != 'billing' { return error('Unexpected input') }
	$if next_plugin ? {
		return 'v2'
	} $else {
		return 'v1'
	}
}

fn main() {
	worker.serve(worker.Plugin{
		name:    'ext.release'
		members: ['version']
		invoke:  version
	}) or { exit(1) }
}
