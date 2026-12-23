module engine

import hashish.internal.guidance
import hashish.internal.model { digest, field, plan_id, sorted_keys, str_field }
import json2

pub fn standards(query string) !json2.Any {
	return guidance.catalog(query, 100)
}

const default_stages = {
	'input':    'plan'
	'context':  'design'
	'agent':    'build'
	'security': 'verify'
	'output':   'release'
	'exit':     'operate'
}

// Derive stage guidance from the reviewed plan, never a caller's proposed
// skill or tool. Keep both commitments visible for independent inspection.
fn (h Harness) node_review(workflow string, node map[string]json2.Any, stage string) !json2.Any {
	entry := h.security.manifests[workflow + '/' + str_field(node, 'id')] or {
		return error('Unknown workflow or node')
	}
	kind := str_field(node, 'kind')
	phase := if stage == '' { default_stages[kind] } else { stage }
	mut facts := []string{}
	mut omitted := false
	if skill := h.broker.skills[str_field(node, 'skill')] {
		facts << skill.steps.join(' ')
		if skill.description.len <= 4096 { facts << skill.description } else { omitted = true }
	}
	mut report := entry.as_map().clone()
	report['guidance'] = guidance.decide(phase, kind, str_field(node, 'outcome'), facts)!
	if omitted { report['omittedSkillDescription'] = true }
	report['approvalDigest'] = h.broker.pin
	report['decisionDigest'] = digest(report)
	return report
}

fn (h Harness) reviews() !map[string]json2.Any {
	mut reports := map[string]json2.Any{}
	for name in sorted_keys(h.plans.keys()) {
		for node in h.plans[name].nodes {
			reports[name + '/' + str_field(node, 'id')] = h.node_review(name, node, '')!
		}
	}
	return reports
}

// Offer questions and guardrails to a master agent before it invokes the
// workflow. No private registry, arguments or execution data in discovery.
fn (h Harness) stage_hints(name string) !json2.Any {
	mut stages := []json2.Any{}
	for node in h.plans[name].nodes {
		report := h.node_review(name, node, '')!.as_map()
		guide := field(report, 'guidance').as_map()
		mut hints := []json2.Any{}
		for item in field(guide, 'considerations').as_array() {
			rule := item.as_map()
			hints << json2.Any({
				'id':        field(rule, 'id')
				'question':  field(rule, 'question')
				'guardrail': field(rule, 'guardrail')
			})
		}
		stages << json2.Any({
			'node':           field(node, 'id')
			'stage':          field(guide, 'stage')
			'decisionDigest': field(report, 'decisionDigest')
			'considerations': json2.Any(hints)
		})
	}
	return json2.Any(stages)
}

pub fn review_stage(root string, path string, workflow string, node string, stage string) !json2.Any {
	if !plan_id(workflow) || !plan_id(node) { return error('Invalid workflow or node ID') }
	h := load_harness(root, path)!
	p := h.plans[workflow] or { return error('Unknown workflow or node') }
	for item in p.nodes {
		if str_field(item, 'id') == node { return h.node_review(workflow, item, stage)! }
	}
	return error('Unknown workflow or node')
}

pub fn review_rules(root string, path string, workflow string, node string) !json2.Any {
	return review_stage(root, path, workflow, node, '')
}
