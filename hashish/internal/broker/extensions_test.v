module broker

import hashish.internal.catalog { load_catalog }
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os

// Use a valid manifest without installing a worker. Registry inspection,
// discovery and schema failures must never require process execution.
const candidate = '{
  "productId":"dispatch", "master":"master", "agents":{"master":[],"worker":["score","feed"],"other":[]},
  "extensions":{
    "ext.score":{"protocol":1,"kind":"tool","digest":"DIGEST","input":{"priority":"integer"},"output":{"urgent":"boolean"}},
    "ext.feed":{"protocol":1,"kind":"connector","digest":"DIGEST","input":{},"output":{"records":"array"}},
    "ext.stats":{"protocol":1,"kind":"exporter","digest":"DIGEST","input":{},"output":{"text":"string"}}
  },
  "tools":["ext.score","ext.feed","ext.stats","catalog.review","catalog.publish"],
  "skills":{
    "score":{"description":"Score","steps":["ext.score"]},
    "feed":{"description":"Review","steps":["ext.feed","catalog.review"]},
    "stats":{"description":"Summary","steps":["ext.stats"]}
  },
  "toolchains":["v-native","extension-v1"],"mcps":[],"productManagement":["catalog.publish"],"directives":[]
}'

fn extension_policy(source string) !map[string]json2.Any {
	return parse_json(source.replace('DIGEST', sha('fixture')))!.as_map()
}

fn test_review_requires_opt_in_closed_manifests_and_restricted_composition() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	b := new_broker(c, extension_policy(candidate)!)!
	for mutation in [
		[',"extension-v1"', ''],
		['"tools":["ext.score",', '"tools":['],
		['"tools":[', '"tools":["ext.absent",'],
		['ext.score', 'context.query'],
		['ext.score', 'ext.../command'],
		['ext.score', 'ext.a.b'],
		['"protocol":1', '"protocol":2'],
		['"protocol":1', '"protocol":"1"'],
		['"kind":"tool"', '"kind":"script"'],
		['"kind":"tool"', '"kind":"tool","command":"app"'],
		['DIGEST', 'sha256:1234'],
		['DIGEST', 'sha256:' + 'A'.repeat(64)],
		['"urgent":"boolean"', '"urgent":"number"'],
		['"urgent":"boolean"', ''],
		['"priority":"integer"', '"a.b":"integer"'],
		['"records":"array"', '"property":"array"'],
		['"input":{}', '"input":{"user":"string"}'],
		['"steps":["ext.feed","catalog.review"]', '"steps":["ext.feed"]'],
		['"steps":["ext.feed","catalog.review"]', '"steps":["ext.feed","catalog.publish"]'],
		['"steps":["ext.score"]', '"steps":["ext.score","catalog.review"]'],
		['"steps":["ext.score"]', '"steps":["ext.score"],"backend":"mongodb"'],
		['"steps":["ext.stats"]', '"steps":["catalog.review","ext.stats"],"backend":"mongodb"'],
	] {
		bad := candidate.replace(mutation[0], mutation[1])
		assert bad != candidate
		if _ := new_broker(c, extension_policy(bad)!) {
			assert false, 'Unexpectedly accepted ' + mutation[1]
		}
	}
	changed := extension_policy(candidate.replace('DIGEST', sha('new worker')))!
	assert new_broker(c, changed)!.pin != b.pin
	assert !contracts.extension_scope(false, true, 'ext.x', true)
	assert !contracts.extension_scope(true, false, 'ext.x', true)
	assert !contracts.extension_scope(true, true, 'ext.x', false)
	assert !contracts.extension_scope(true, true, '', true)
}

fn test_discovery_inputs_and_directives_use_the_same_grant() ! {
	c := load_catalog(os.join_path(@VMODROOT, 'examples', 'dispatch'))!
	b := new_broker(c, extension_policy(candidate)!)!
	assert field(b.contract('other').as_map(), 'tools').as_array().len == 0
	tools := field(b.contract('worker').as_map(), 'tools').as_array()
	assert tools.map(str_field(it.as_map(), 'name')) == ['feed', 'score']
	assert !encode(tools).contains('sha256:')
	worker := b.authorize('worker', 'score')!
	worker.validate_args({
		'priority': json2.Any(5)
	})!
	for bad in ['{}', '{"priority":false}', '{"priority":1.5}', '{"priority":9007199254740992}',
		'{"priority":2,"name":"ext.stats"}'] {
		if _ := worker.validate_args(parse_json(bad)!.as_map()) {
			assert false, bad
		}
	}
	for name in ['stats', 'feed'] {
		skill := b.authorize('master', name)!
		skill.validate_args(map[string]json2.Any{})!
		if _ := skill.validate_args({
			'user': json2.Any('anonymous')
		}) {
			assert false
		}
	}
	for target in ['ext.feed', 'catalog.review', 'ext.score'] {
		mut policy := extension_policy(candidate)!
		policy['directives'] = parse_json('[{"id":"stop","standard":"IT","statement":"Blocked",
			"requires":[],"deny":["' + target + '"],"denyIfMissing":[]}]')!
		blocked := new_broker(c, policy)!
		name := if target == 'ext.score' { 'score' } else { 'feed' }
		for actor in ['master', 'worker'] {
			assert !encode(blocked.contract(actor)).contains('"name":"' + name + '"')
			if _ := blocked.authorize(actor, name) {
				assert false
			} else {
				assert err.msg().contains(target + ' denied by')
			}
		}
	}
}
