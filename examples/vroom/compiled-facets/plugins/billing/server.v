module main

import json2
import modules.messages
import sdk.worker

fn invoke(method string, request string) !string {
	fields := json2.decode[map[string]json2.Any](request, strict: true)!
	if method != 'review' || fields['kind']!.str() != 'person' || fields['actor']!.str() != 'casey' {
		return error('Unauthorized review')
	}
	return json2.encode({
		'status':   messages.status()
		'reviewer': fields['actor']!.str()
	})
}

fn main() {
	worker.serve(worker.Plugin{
		name:    'ext.billing'
		members: ['review']
		invoke:  invoke
	}) or { exit(1) }
}
