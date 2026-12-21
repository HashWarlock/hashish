module hashish

import hashish.internal.contracts
import json2
import os

// A host supplies identity and approval independently of the untrusted request.
// Re-read the policy on every call, including long-lived MCP sessions.
struct Host {
	path     string
	actor    string
	approval string
	publish  string
	user     string
	identify fn () !Identity = oauth_identity
}

fn harness_host(path string) Host {
	return Host{
		path:     path
		actor:    os.getenv('HASHSTACK_AGENT')
		approval: os.getenv('HASHSTACK_POLICY_SHA256')
		publish:  os.getenv('HASHSTACK_PUBLISH_SHA256')
	}
}

fn (host Host) open(root string, mcp bool) !Harness {
	return approved_harness(root, host.path, host.actor, host.approval, mcp)!
}

fn (b Broker) permits(actor string, tool string) bool {
	for name, skill in b.skills {
		if tool !in skill.steps { continue }
		b.authorize(actor, name) or { continue }
		return true
	}
	return false
}

// Layer the current, verified catalog, active controls, durable history and any
// request-local evidence. No external data is ever written into the FTS cache.
fn (h Harness) view(actor string, evidence Graph) !Graph {
	memory := memory_graph(h.root, h.broker.product_id)!
	include_cases := h.broker.permits(actor, 'case.get')
	mut graph := Graph{}
	mut ids := map[string]bool{}
	for part in [h.graph, h.broker.controls, h.security.graph, memory, evidence] {
		for node in part.nodes {
			if !include_cases && node.kind == 'case' { continue }
			if node.id in ids { return error('Ambiguous graph node: ' + node.id) }
			ids[node.id] = true
			graph.nodes << node
		}
	}
	for part in [h.graph, h.broker.controls, h.security.graph, memory, evidence] {
		for edge in part.edges {
			if edge.from in ids && edge.to in ids { graph.edges << edge }
		}
	}
	return graph
}

// Bind a publication to exactly the reviewed evidence, routing, policy, backend
// and full catalog. The approval comes from the operator, never tool arguments.
fn (h Harness) review_digest(backend string, evidence Graph) string {
	return digest(strings_any([h.broker.pin, backend, digest(h.product), evidence.digest]))
}

fn (h Harness) invoke(host Host, name string, args map[string]json2.Any) !json2.Any {
	skill := h.broker.authorize(host.actor, name)!
	skill.validate_args(args)!
	first := skill.steps.first()
	last := skill.steps.last()
	mut input := args.clone()
	mut evidence := Graph{}
	if first in ['catalog.compare', 'catalog.review'] {
		if last == 'catalog.publish' && host.publish == '' {
			return error('Publishing needs a reviewed HASHSTACK_PUBLISH_SHA256')
		}
		records := if first == 'catalog.compare' {
			field(args, 'records').as_array()
		} else {
			connector_pull(skill.backend, h.broker.product_id)!
		}
		input.delete('records')
		delta, updates := reconcile(h.product, records)!
		fingerprint := h.review_digest(skill.backend, delta)
		if last == 'catalog.publish' {
			if !contracts.publication_allowed(first, skill.backend, host.publish, host.publish == fingerprint) {
				return error('Review digest mismatch. Review current catalog and source records.')
			}
			return connector_publish(skill.backend, h.broker.product_id, h.product, updates)!
		}
		if first == last {
			return {
				'reviewDigest': json2.Any(fingerprint)
				'productId':    h.broker.product_id
				'backend':      skill.backend
				'recordCount':  records.len
				'updates':      json2.Any(updates)
			}
		}
		evidence = delta
	}
	if last.starts_with('context.') {
		return context_tool(h.view(host.actor, evidence)!, last, input)!
	}
	if 'links' in input {
		graph := h.view(host.actor, Graph{})!
		for link in string_list(input, 'links') {
			if !graph.nodes.any(it.id == link) { return error('Unknown link: ' + link) }
		}
	}
	actor := if host.user == '' { host.actor } else { host.actor + '@' + host.user }
	return memory_tool(h.root, h.broker.product_id, actor, last, input)!
}

// All public harness operations authenticate the caller, including embedded calls.
pub fn run_skill(root string, policy string, request map[string]json2.Any) !json2.Any {
	return harness_host(policy).call(root, Operation{ action: 'cli.run', request: request })!
}

pub fn run_request(root string, policy string, path string) !json2.Any {
	return harness_host(policy).call(root, Operation{ action: 'cli.run', path: path })!
}

pub fn list_skills(root string, policy string) !json2.Any {
	return harness_host(policy).call(root, Operation{ action: 'cli.skills' })!
}

pub fn activity(root string, policy string, user string, trace string, limit int) !json2.Any {
	return harness_host(policy).call(root, Operation{ action: 'cli.activity', filter_user: user, filter_trace: trace, limit: limit })!
}
