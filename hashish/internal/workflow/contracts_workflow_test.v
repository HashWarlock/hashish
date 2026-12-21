module workflow

import hashish.internal.model { field, parse_json }
fn test_exit_requires_all_typed_criteria_including_the_last() ! {
	criteria := parse_json('[{"op":"nonempty","field":"data"},
		{"op":"atLeast","field":"size","value":-2},
		{"op":"equals","field":"ok","value":true}]')!
	assert workflow_exit(criteria, parse_json('{"data":[1],"size":-2,"ok":true}')!)!
	for bad in ['{}', '[]', 'null', '{"data":[],"size":1,"ok":true}', '{"data":"  ","size":1,"ok":true}',
		'{"data":[1],"size":-3,"ok":true}', '{"data":[1],"size":"2","ok":true}',
		'{"data":[1],"size":true,"ok":true}', '{"data":[1],"size":-1,"ok":"true"}',
		'{"data":[1],"size":1,"ok":false}', '{"data":[1],"size":1}'] {
		if _ := workflow_exit(criteria, parse_json(bad)!) {
			assert false, bad
		}
	}
	output := parse_json('{"data":[1],"size":2,"ok":true}')!
	for bad in ['null', '[]', '{}', '[{}]', '[{"op":"unsupported","field":"ok"}]',
		'[{"op":"equals","field":"ok"}]', '{"0":{"op":"nonempty","field":"data"}}'] {
		if _ := workflow_exit(parse_json(bad)!, output) {
			assert false, bad
		}
	}
}

fn test_exit_numbers_must_be_exact_at_review_and_execution() ! {
	fields := parse_json('{"size":{"type":"integer","path":"read.totalBytes"}}')!.as_map()
	for op in ['atLeast', 'equals'] {
		for literal in ['-9007199254740992', '9007199254740992', '9007199254740993', '1.25'] {
			node := parse_json('{"criteria":[{"field":"size","op":"${op}","value":${literal}}]}')!
			if _ := plan_exit(node.as_map(), fields) {
				assert false, literal
			}
		}
		for literal in ['-9007199254740991', '0', '9007199254740991'] {
			node := parse_json('{"criteria":[{"field":"size","op":"${op}","value":${literal}}]}')!
			plan_exit(node.as_map(), fields)!
			criteria := field(node.as_map(), 'criteria')
			assert workflow_exit(criteria, parse_json('{"size":${literal}}')!)!
			if _ := workflow_exit(criteria, parse_json('{"size":9007199254740993}')!) {
				assert false, 'Unsafe integer released'
			}
		}
	}
}
