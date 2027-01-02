module main

import json2
import os
import sdk.worker

// Echo only the host envelope, never fields from the tool's arguments.
fn inspect(method string, raw string) !string {
	request := json2.decode[map[string]json2.Any](raw, strict: true)!
	if method != 'inspect' || request.len != 6 || request['receipt']!.str() == '' {
		return error('invalid call')
	}
	return json2.encode({
		'pid':        json2.Any(os.getpid())
		'callerKey':  request['callerKey']!
		'agentThing': request['agentThing']!
		'session':    request['session']!
		'tick':       request['tick']!
	})
}

fn main() {
	worker.serve(worker.Plugin{ name: 'ext.billing', members: ['inspect'], invoke: inspect }) or { exit(1) }
}
