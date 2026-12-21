module hashish

import hashish.internal.contracts
import json2
import time

// A rule can apply to many nodes. The binding key is a policy-approved
// workflow and node, never a label or result supplied by the caller.
struct SecurityRule {
	id     string
	detail map[string]json2.Any
	check  map[string]json2.Any
}

struct SecurityAgent {
	id        string
	graph     Graph
	rules     map[string][]SecurityRule
	manifests map[string]json2.Any
	inactive  []string
}

fn security_target(node map[string]json2.Any) string {
	return str_field(node, 'kind') + '/' + str_field(node, 'outcome')
}

fn compile_security(b Broker, plans map[string][]map[string]json2.Any) !SecurityAgent {
	mut graph := GraphBuilder{ main_id: 'product:' + b.product_id }
	mut targets := map[string][]string{}
	mut nodes := map[string]map[string]json2.Any{}
	for workflow in sorted_keys(plans.keys()) {
		for node in plans[workflow] {
			name := workflow + '/' + str_field(node, 'id')
			nodes[name] = node
			targets[security_target(node)] << name
			graph.own('requires', 'outcome', name, str_field(node, 'outcome'), {
				'kind':          field(node, 'kind')
				'outcome':       field(node, 'outcome')
				'securityAgent': json2.Any(b.security_agent)
			}, 'policy#/workflows/' + workflow)!
		}
	}
	mut rules := map[string][]SecurityRule{}
	mut inactive := []string{}
	for key in sorted_keys(b.packs.keys()) {
		pack := field(b.packs, key).as_map()
		id := str_field(pack, 'id')
		metadata := {
			'pack':       json2.Any(key)
			'publisher':  field(pack, 'publisher')
			'version':    field(pack, 'version')
			'packDigest': json2.Any(digest(pack))
		}
		standard := graph.own('adopts', 'standard', id, str_field(pack, 'publisher'), metadata, key)!
		mut active := 0
		for entry in field(pack, 'controls').as_array() {
			control := entry.as_map()
			cid := str_field(control, 'id')
			url := str_field(control, 'url')
			control_info := {
				'control':   json2.Any(cid)
				'citation':  field(control, 'citation')
				'url':       field(control, 'url')
				'statement': field(control, 'statement')
			}
			clause := graph.add('control', id + '/' + cid, str_field(control, 'citation'), control_info, url)!
			graph.link(standard, 'defines', clause)
			for item in field(control, 'rules').as_array() {
				spec := item.as_map()
				rid := id + '.' + str_field(spec, 'id')
				matches := targets[security_target(spec)] or {
					inactive << rid
					continue
				}
				predicate := field(spec, 'check').as_map()
				mut detail := metadata.clone()
				for k, v in control_info { detail[k] = v }
				detail['id'] = rid
				detail['check'] = predicate
				rule := graph.add('rule', 'outcome/' + rid, str_field(control, 'statement'), detail, url)!
				graph.link(clause, 'activates', rule)
				for name in matches {
					if rules[name].len >= contracts.max_rules_for_node { return error('Too many rules for ' + name) }
					graph.link(rule, 'checks', 'outcome:' + name)
					rules[name] << SecurityRule{rid, detail, predicate}
					active++
				}
			}
		}
		if active == 0 { return error('Security pack has no matching node outcome: ' + key) }
	}
	mut manifests := map[string]json2.Any{}
	for name in sorted_keys(nodes.keys()) {
		node := nodes[name]
		applied := rules[name] or { return error('No security rules for ' + name + ' (' + security_target(node) + ')') }
		mut manifest := {
			'workflow':      json2.Any(name.all_before('/'))
			'node':          field(node, 'id')
			'kind':          field(node, 'kind')
			'outcome':       field(node, 'outcome')
			'securityAgent': json2.Any(b.security_agent)
			'rules':         json2.Any(applied.map(json2.Any(it.detail)))
		}
		manifest['rulesetDigest'] = digest(manifest)
		manifests[name] = manifest
	}
	return SecurityAgent{b.security_agent, graph.snapshot(map[string]json2.Any{}, ''), rules, manifests, inactive}
}

// Operator inspection uses the exact same plan that the authenticated runtime executes.
pub fn review_rules(root string, path string, workflow string, node string) !json2.Any {
	if !plan_id(workflow) || !plan_id(node) { return error('Invalid workflow or node ID') }
	h := load_harness(root, path)!
	entry := h.security.manifests[workflow + '/' + node] or { return error('Unknown workflow or node') }
	mut report := entry.as_map().clone()
	report['approvalDigest'] = h.broker.pin
	return report
}

fn evidence_matches(result json2.Any, context json2.Any) bool {
	if result !is map[string]json2.Any || context !is map[string]json2.Any { return false }
	items := field(context.as_map(), 'evidence')
	if items !is []json2.Any || items.as_array().len == 0 { return false }
	// The verified-record profile binds the selected result to the top-ranked
	// evidence. A valid-looking digest alone would not establish provenance.
	first := items.as_array()[0].as_map()
	for name in ['id', 'source', 'hash'] {
		expected := str_field(first, name)
		if catalog_blank(expected) || expected != str_field(result.as_map(), name) { return false }
	}
	return valid_principal(str_field(first, 'hash'))
}

// Check the exact output page and byte count against the completed worker
// result. Untrusted input cannot substitute page text with the same labels.
fn page_matches(result json2.Any, records []json2.Any) bool {
	if result !is map[string]json2.Any { return false }
	out := result.as_map()
	for record in records {
		if record !is map[string]json2.Any { continue }
		data := record.as_map()
		mut matched := true
		for key, source in {
			'id':     'id'
			'hash':   'hash'
			'source': 'source'
			'page':   'chunk'
			'bytes':  'totalBytes'
		} {
			if key !in out || source !in data || encode(field(out, key)) != encode(field(data, source)) {
				matched = false
				break
			}
		}
		if matched { return true }
	}
	return false
}

fn recorded_steps(trace RunTrace, completed []string) !bool {
	if !valid_principal(trace.user) || completed.len == 0 { return false }
	mut db := connect_sqlite(audit_path(trace.root)!, sqlite_read_only)!
	defer { db.close() }
	db.exec(audit_pragmas)!
	rows := db.query("SELECT node FROM activity WHERE trace = ? AND principal = ?
		AND outcome = 'success' AND (action LIKE 'node.%' OR action LIKE 'skill.%')
		ORDER BY node LIMIT 33", [trace.id, trace.user])!
	return rows.map(it[0]) == sorted_keys(completed)
}

fn (security SecurityAgent) enforce(workflow string, planned map[string]json2.Any, result json2.Any, context json2.Any,
	records []json2.Any, completed []string, trace RunTrace) ! {
	node := str_field(planned, 'id')
	name := workflow + '/' + node
	rules := security.rules[name] or { return error('No approved ruleset') }
	if rules.len == 0 { return error('Empty ruleset') }
	manifest := security.manifests[name] or { return error('No approved ruleset') }
	spec := manifest.as_map()
	entries := field(spec, 'rules')
	if entries !is []json2.Any { return error('Invalid ruleset manifest') }
	reviewed := entries.as_array()
	same_agent := security.id != '' && security.id == str_field(spec, 'securityAgent')
	same_target := node == str_field(spec, 'node') && workflow == str_field(spec, 'workflow')
	same_outcome := str_field(planned, 'kind') == str_field(spec, 'kind')
		&& str_field(planned, 'outcome') == str_field(spec, 'outcome')
	if !contracts.ruleset_bound(reviewed.len, rules.len, same_agent, same_target, same_outcome) {
		return error('Ruleset does not match the approved manifest')
	}
	mut approved := 0
	mut complete := false
	for index, rule in rules {
		// A same-length substitution or reordering must not bypass a reviewed check.
		expected := reviewed[index].as_map()
		if rule.id != str_field(expected, 'id')
			|| render(rule.check, .canonical) != render(field(expected, 'check'), .canonical) {
			return error('Rule does not match the approved manifest')
		}
		timer := time.new_stopwatch()
		allow := match str_field(rule.check, 'op') {
			'evidenceMatch' { evidence_matches(result, context) }
			'pageMatch' { page_matches(result, records) }
			'recordedSteps' { recorded_steps(trace, completed) or { false } }
			else { outcome_passes(rule.check, result) }
		}
		approved, complete = contracts.checks_advance(reviewed.len, approved, index, allow)
		trace.event(security.id, 'rule.' + rule.id, node, if approved < 0 { 'denied' } else { 'success' }, timer)!
		if approved < 0 { return error('Security rule ' + rule.id + ' denied the outcome') }
	}
	if !complete { return error('Incomplete ruleset') }
}
