module engine

import hashish.internal.model { digest, encode, field, pretty, str_field, string_list, valid_digest }
import hashish.internal.storage { read_object, write_new }
import json2
import os
import rand

const review_root = os.join_path(@VMODROOT, 'examples', 'dispatch')
const review_registry = os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json')

// Verify both independent commitments using only the published fields.
fn check_review_digests(report json2.Any, pin string, catalog string) {
	mut body := report.as_map().clone()
	assert str_field(body, 'approvalDigest') == pin
	guide := field(body, 'guidance').as_map()
	assert str_field(guide, 'catalogDigest') == catalog
	assert field(guide, 'advisory').bool()
	decision := str_field(body, 'decisionDigest')
	body.delete('decisionDigest')
	assert decision == digest(body)
	ruleset := str_field(body, 'rulesetDigest')
	for key in ['rulesetDigest', 'guidance', 'approvalDigest'] { body.delete(key) }
	assert ruleset == digest(body)
}

fn test_review_binds_each_stage_to_the_catalog_and_unchanged_enforcement() ! {
	summary := review_policy(review_root, review_registry)!.as_map()
	pin := str_field(summary, 'approvalDigest')
	catalog := str_field(summary, 'guidanceCatalog')
	assert valid_digest(pin) && valid_digest(catalog)
	assert catalog == str_field(standards('AC-2')!.as_map(), 'catalogDigest')
	product := read_object(os.join_path(review_root, 'product.json'))!
	assert pin == digest(json2.Any({
		'registry':        field(summary, 'registry')
		'guidanceCatalog': field(summary, 'guidanceCatalog')
		'securityPacks':   field(summary, 'securityPacks')
		'standards':       json2.Any(read_object(os.join_path(review_root, 'standards.json'))!)
		'traits':          field(product, 'traits')
	}))
	reports := field(summary, 'rulesets').as_map()
	assert reports.len == 6
	stages := {
		'request':  'plan'
		'briefing': 'design'
		'check':    'verify'
		'fetch':    'build'
		'result':   'release'
		'finish':   'operate'
	}
	for node, phase in stages {
		report := reports['inspect/' + node]!
		check_review_digests(report, pin, catalog)
		assert report == review_stage(review_root, review_registry, 'inspect', node, phase)!
		guide := field(report.as_map(), 'guidance').as_map()
		assert str_field(guide, 'stage') == phase
	}
	original := reports['inspect/result']!.as_map()
	response := review_stage(review_root, review_registry, 'inspect', 'result', 'respond')!
	check_review_digests(response, pin, catalog)
	assert response == review_stage(review_root, review_registry, 'inspect', 'result', 'respond')!
	assert field(response.as_map(), 'rules') == field(original, 'rules')
	assert field(response.as_map(), 'rulesetDigest') == field(original, 'rulesetDigest')
	assert field(response.as_map(), 'decisionDigest') != field(original, 'decisionDigest')
	assert review_rules(review_root, review_registry, 'inspect', 'result')! == json2.Any(original)
}

fn test_discovery_exposes_only_public_stage_hints_to_unrestricted_master() ! {
	h := load_harness(review_root, review_registry)!
	reports := h.reviews()!
	for action in ['cli.skills', 'mcp.list'] {
		op := Operation{ action: action }
		master := Host{ actor: h.broker.master }
		for actor in ['analyst', 'mapper', 'guard'] {
			list := h.dispatch(Host{ actor: actor }, op, UserAccess{})!
			assert !encode(list).contains('hashish.dev/advisoryStages')
			assert !encode(list).contains('workflow.inspect')
		}
		restricted := h.dispatch(master, op, UserAccess{ workflow_only: true })!
		only := field(restricted.as_map(), 'tools').as_array()
		assert only.len == 1 && str_field(only[0].as_map(), 'name') == 'workflow.inspect'
		assert '_meta' !in only[0].as_map()
		allowed := h.dispatch(master, op, UserAccess{})!
		tools := field(allowed.as_map(), 'tools').as_array()
		assert tools.filter('_meta' in it.as_map()).len == 1
		workflow := tools.filter(str_field(it.as_map(), 'name') == 'workflow.inspect')
		assert workflow.len == 1
		meta := field(workflow[0].as_map(), '_meta').as_map()
		hints := field(meta, 'hashish.dev/advisoryStages').as_array()
		assert hints.len == reports.len
		mut seen := map[string]bool{}
		for hint in hints {
			row := hint.as_map()
			node := str_field(row, 'node')
			assert row.len == 4 && node !in seen
			seen[node] = true
			full := reports['inspect/' + node]!.as_map()
			guide := field(full, 'guidance').as_map()
			assert field(row, 'decisionDigest') == field(full, 'decisionDigest')
			assert field(row, 'stage') == field(guide, 'stage')
			items := field(row, 'considerations').as_array()
			controls := field(guide, 'considerations').as_array()
			assert items.len > 0 && items.len == controls.len
			for i, item in items {
				assert item.as_map().len == 3
				for key in ['id', 'question', 'guardrail'] {
					assert str_field(item.as_map(), key) == str_field(controls[i].as_map(), key)
				}
			}
		}
	}
}

fn test_review_reacts_to_policy_facts_without_echoing_raw_text_in_hints() ! {
	mut policy := read_object(review_registry)!
	mut skills := policy['skills']!.as_map().clone()
	mut skill := skills['brief']!.as_map().clone()
	skill['description'] = 'Apply PII controls to an API. Opaque test marker omega123.'
	skills['brief'] = skill
	policy['skills'] = skills
	path := os.join_path(os.temp_dir(), 'review-' + rand.uuid_v4() + '.json')
	write_new(path, pretty(policy))!
	defer { os.rm(path) or {} }
	prior := review_rules(review_root, review_registry, 'inspect', 'briefing')!.as_map()
	updated := review_rules(review_root, path, 'inspect', 'briefing')!.as_map()
	assert field(prior, 'approvalDigest') != field(updated, 'approvalDigest')
	assert field(prior, 'decisionDigest') != field(updated, 'decisionDigest')
	assert field(prior, 'rulesetDigest') == field(updated, 'rulesetDigest')
	assert 'transport-protection' in string_list(field(updated, 'guidance').as_map(), 'signals')
	h := load_harness(review_root, path)!
	assert !encode(updated).contains('omega123')
	assert !encode(h.stage_hints('inspect')!).contains('omega123')
}
