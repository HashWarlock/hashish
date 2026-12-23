module security

import hashish.internal.model { parse_json, sha }
import json2

fn test_outcome_check_rejects_malformed_checks() ! {
	for raw in [
		'{}',
		'{"op":"utf8"}',
		'{"op":"utf8","path":null}',
		'{"op":"eval","path":"$","value":true}',
		'{"op":"nonempty","path":"$","debug":true}',
		'{"op":"noCredentials","path":"$","value":false}',
		'{"op":"minItems","path":"$","value":2,"extra":2}',
		'{"op":"minItems","path":"$","value":65537}',
		'{"op":"equals","path":"$"}',
		'{"op":"allowedFields","path":"$","value":"page"}',
		'{"op":"allowedFields","path":"$","value":[]}',
		'{"op":"allowedFields","path":"$","value":["page",2]}',
		'{"op":"allowedFields","path":"$","value":["page","page"]}',
		'{"op":"allowedFields","path":"$","value":["page.*"]}',
	] {
		check := parse_json(raw)!.as_map()
		assert !outcome_passes(check, json2.Any('unchanged'))
		validate_outcome_check(check) or { continue }
		assert false, raw
	}
	for bad in ['null', '"100"', '1.25', 'true', '0', '-1', '16777217'] {
		check := parse_json('{"op":"maxBytes","path":"$","value":' + bad + '}')!
		validate_outcome_check(check.as_map()) or { continue }
		assert false, bad
	}
	for bad in ['null', '[]', '{}', '1.5', '9007199254740992', '-9007199254740992'] {
		check := parse_json('{"op":"equals","path":"$","value":' + bad + '}')!
		validate_outcome_check(check.as_map()) or { continue }
		assert false, bad
	}
	for path in ['', '.', '..', '.page', 'page.', 'page..x', 'a.b[0]', r'$.page', 'page.00', 'page.-1',
		'page.1000000000', 'go()', 'a.**', 'a.*[0]', 'a. b', 'a'.repeat(65), 'a.'.repeat(32) + 'x',
		'a'.repeat(2500)] {
		check := {
			'op':   json2.Any('nonempty')
			'path': json2.Any(path)
		}
		validate_outcome_check(check) or { continue }
		assert false, path
	}
}

fn test_outcome_path_requires_every_array_element() ! {
	one := parse_json('{"op":"nonempty","path":"items.0.tags.0"}')!.as_map()
	all := parse_json('{"op":"nonempty","path":"items.*.tags.*"}')!.as_map()
	good := parse_json('{"items":[{"tags":["one"]},{"tags":["two","three"]}]}')!
	assert outcome_passes(one, good)
	assert outcome_passes(all, good)
	for bad in ['{}', '{"items":[]}', '{"items":null}', '{"items":{"0":{"tags":["one"]}}}',
		'{"items":[{"tags":{"0":"one"}}]}'] {
		assert !outcome_passes(one, parse_json(bad)!)
		assert !outcome_passes(all, parse_json(bad)!)
	}
	for bad in ['{}', '{"tags":[]}', '{"tags":["two",""]}', '{"tags":[null]}', '{"tags":[1]}',
		'{"tags":["   "]}'] {
		value := parse_json('{"items":[{"tags":["one"]},' + bad + ']}')!
		assert outcome_passes(one, value)
		assert !outcome_passes(all, value)
	}
}

fn test_outcome_scalar_and_container_contracts() ! {
	for row in [
		['{"op":"minItems","path":"$","value":2}', '[1,2]', '[1]', '{"a":1,"b":2}'],
		['{"op":"equals","path":"$","value":true}', 'true', 'false', '1', '"true"'],
		['{"op":"equals","path":"$","value":"1"}', '"1"', '1', 'true', '["1"]'],
		['{"op":"equals","path":"$","value":1}', '1', '1.5', 'false', '"1"'],
		['{"op":"maxBytes","path":"$","value":2}', '"é"', '"€"', '[1]'],
		['{"op":"maxBytes","path":"$","value":7}', '{"a":1}', '{"a":12}', '{"a":"1"}'],
		['{"op":"allowedFields","path":"$","value":["id","data"]}', '{"id":1}', '{}',
			'{"data":[],"extra":false}', '["id"]'],
		['{"op":"nonempty","path":"$"}', '{"x":0}', '{}', '[]', '" "', 'false', '0'],
		['{"op":"noControls","path":"$"}', '"☃"', r'"\n"', r'"a\u0000"', r'"\u007f"', '1'],
	] {
		check := parse_json(row[0])!.as_map()
		validate_outcome_check(check)!
		assert outcome_passes(check, parse_json(row[1])!), row[0]
		for bad in row[2..] {
			assert !outcome_passes(check, parse_json(bad)!), '${row[0]} accepted ${bad}'
		}
	}
	hash := parse_json('{"op":"sha256","path":"$"}')!.as_map()
	assert outcome_passes(hash, json2.Any(sha('evidence')))
	for bad in ['a'.repeat(64), 'sha256:' + 'A'.repeat(64), 'sha256:' + 'z'.repeat(64),
		'sha256:' + 'a'.repeat(63)] {
		assert !outcome_passes(hash, json2.Any(bad))
	}
}

fn test_outcome_scans_keys_values_and_limits_depth() ! {
	utf := parse_json('{"op":"utf8","path":"$"}')!.as_map()
	assert outcome_passes(utf, parse_json('{"ś":["🐙","δ"]}')!)
	assert !outcome_passes(utf, json2.Any({
		'\xff': json2.Any('safe')
	}))
	assert !outcome_passes(utf, json2.Any([json2.Any({
		'a': json2.Any('\xc3')
	})]))
	large := parse_json('['.repeat(65) + '1' + ']'.repeat(65))!
	assert !outcome_passes(utf, large)
	for raw in ['{"op":"noCredentials","path":"$"}', '{"op":"maxBytes","path":"$","value":200}'] {
		assert !outcome_passes(parse_json(raw)!.as_map(), large)
	}
}

fn test_outcome_credential_markers() ! {
	check := parse_json('{"op":"noCredentials","path":"$"}')!.as_map()
	assert outcome_passes(check, parse_json('{"tokenCount":4,"comment":"token management"}')!)
	for raw in ['{"data":[{"api-key":"x"}]}', '{"AccessToken":"x"}', '{"AUTHORIZATION":true}',
		'{"Client_Secret":null}', '{"details":[{"id_token":"value"}]}'] {
		assert !outcome_passes(check, parse_json(raw)!)
	}
	for text in ['Bearer abcd', 'header: BEARER  token-123', 'bearer\tx.y.z',
		'Authorization: Bearer token', 'Authorization: Basic example', 'password: example', 'Bearer token.ABC', 'Bearer token-123',
		'https://example.com/?access_token=abc', r'prefix {"refresh_token"   : "value"',
		r'{\"password\":\"value\"}', '{"privateKey":"secret"}', 'api_key=sensitive',
		'export GH_TOKEN=fixture', 'GITHUB_TOKEN = fixture', 'HASHSTACK_NEO4J_PASSWORD=fixture',
		'{"HASHSTACK_MONGODB_URI":"fixture"}', 'mongodb+srv://name:fixture@db.example',
		'neo4j+s://user:fixture@db.example', 'https://u:p@example.org/path',
		'ghp_' + 'x'.repeat(32), 'github_pat_' + 'x'.repeat(40)] {
		assert !outcome_passes(check, json2.Any(text))
	}
	for text in ['token', 'Bearer', 'whistleBearer test', 'snake_case', '{"title":"api key"}',
		'Use a short-lived bearer token and sign in again.', 'The bearer access token expires.',
		'Handling bearer tokens.', 'Bearer token', 'GH_TOKEN', 'github_pat_ prefix',
		'mongodb://127.0.0.1:27017', 'https://example.org/users/a@b.test', 'github_pat_short'] {
		assert outcome_passes(check, json2.Any(text))
	}
}
