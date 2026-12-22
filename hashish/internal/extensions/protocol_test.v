module extensions

import hashish.internal.model { field }
import json2

fn test_bad_replies_fail_before_results_reach_the_graph() ! {
	worker := Manifest{ name: 'ext.review', output: {
		'approved': json2.Any('boolean')
	} }
	frame := '{"protocol":1,"name":"ext.review","output":{"approved":false}}'
	result := worker.response(frame)!
	assert field(result.as_map(), 'approved') == json2.Any(false)
	for reply in [
		'not json',
		'null',
		'[]',
		frame + frame,
		frame + '\x00',
		frame + '\xff',
		frame.replace('ext.review', 'ext.other'),
		frame.replace('"protocol":1', '"protocol":"1"'),
		frame.replace('"protocol":1', '"protocol":2'),
		frame.replace('"protocol":1', '"protocol":1,"unexpected":true'),
		frame.replace('{"approved":false}', '[]'),
		frame.replace('{"approved":false}', 'null'),
		frame.replace('"approved":false', ''),
		frame.replace('false', '0'),
		frame.replace('false', '"false"'),
		frame.replace('false', 'false,"secret":"hidden"'),
	] {
		if _ := worker.response(reply) {
			assert false, reply
		} else {
			assert err.msg() == invalid_response
		}
	}
}
