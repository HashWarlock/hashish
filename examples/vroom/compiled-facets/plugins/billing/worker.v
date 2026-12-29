module main

import json2
import modules.messages
import sdk.worker

fn invoke(method string, request string) !string {
	fields := json2.decode[map[string]json2.Any](request, strict: true)!
	if fields['session']!.str() == '' { return error('Missing session') }
	if method == 'sections' {
		return json2.encode({
			'billing': messages.status()
		})
	}
	args := fields['arguments']!.as_map()
	if method != 'inspect' || args['product']!.str() != 'billing' || fields['receipt']!.str() == '' {
		return error('Invalid review')
	}
	return json2.encode({
		'text': messages.status()
	})
}

fn main() {
	worker.serve(worker.Plugin{
		name:    'ext.billing'
		members: ['inspect', 'sections']
		invoke:  invoke
	}) or { exit(1) }
}
