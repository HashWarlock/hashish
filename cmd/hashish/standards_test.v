module main

import os

fn test_standards_cli_searches_embedded_catalog() ! {
	all := execute(parse(['standards'])!)!.as_map()
	assert all['total']!.int() > 1000
	assert all['matches']! == all['total']!
	assert all['items']!.as_array().len == 100 && all['truncated']!.bool()
	for query in ['AC-2(1)', 'nist.ac-2.1', 'NIST automated system account management'] {
		page := execute(parse(['standards', query])!)!.as_map()
		assert page['catalogDigest']! == all['catalogDigest']!
		assert page['matches']!.int() == 1 && !page['truncated']!.bool()
		control := page['items']!.as_array()[0].as_map()
		assert control['id']!.str() == 'nist.ac-2.1'
		assert control['publisher']!.str() == 'NIST'
	}
	if _ := execute(parse(['standards', 'a'.repeat(257)])!) {
		assert false
	}
}

fn test_rules_stage_is_scoped_to_rules_and_requires_one_value() {
	for invalid in [['standards', 'a', 'b'], ['standards', '--policy=p'],
		['standards', '--stage=plan'], ['review', '--stage=verify'], ['skills', '--stage=design'],
		['rules', 'inspect', 'result', '--stage'], ['rules', 'inspect', 'result', '--stage='],
		['rules', 'inspect', 'result', '--stage=verify', '--stage=build'],
		['rules', 'inspect', 'result', '--trace=x'], ['rules', 'inspect', 'result', '--user=x']] {
		if _ := parse(invalid) {
			assert false, 'Unexpected arguments ${invalid}'
		}
	}
}

fn test_rules_and_review_cli_reuse_the_same_policy() ! {
	root := os.join_path(@VMODROOT, 'examples', 'dispatch')
	policy := os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json')
	options := ['--root', root, '--policy', policy]
	review := execute(parse(['review', ...options])!)!.as_map()
	rules := ['rules', 'inspect', 'result', ...options]
	baseline := execute(parse(rules)!)!
	assert baseline == review['rulesets']!.as_map()['inspect/result']!
	assert baseline.as_map()['guidance']!.as_map()['stage']!.str() == 'release'
	assert baseline == execute(parse([...rules, '--stage=release'])!)!
	checked := execute(parse([...rules, '--stage', 'verify'])!)!.as_map()
	assert checked['guidance']!.as_map()['stage']!.str() == 'verify'
	assert checked['approvalDigest']! == review['approvalDigest']!
	assert checked['rulesetDigest']! == baseline.as_map()['rulesetDigest']!
	assert checked['decisionDigest']! != baseline.as_map()['decisionDigest']!
	if _ := execute(parse([...rules, '--stage=auto-approve'])!) {
		assert false
	}
}
