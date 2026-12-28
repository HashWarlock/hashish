module engine

import hashish.internal.auth { Identity, oauth_identity }
import hashish.internal.discussion
import hashish.internal.extensions
import hashish.internal.memory { memory_graph }
import hashish.internal.model { Graph }
import hashish.internal.roomplugins
import hashish.internal.telemetry { RunTrace }
import json2
import os

// A host supplies identity and approval independently of the untrusted request.
// Re-read the policy on every call, including long-lived MCP sessions.
struct Host {
	settings roomplugins.Settings
	path     string
	actor    string
	approval string
	publish  string
	user     string
	trace    RunTrace
	node     string
	// Set only for the approved generation worker after acquiring a durable lease.
	model_turn bool
	// Never derived from CLI or browser input. Set only on a leased poll.
	model_poll bool
	private_job string
	preview extensions.PublishPreview = extensions.ignore_preview
	first_delta extensions.ObserveDelta = extensions.ignore_delta
	stream_observer extensions.StreamObserver
	// Set only by MapSession after checking each portfolio member.
	map_products []string
	// Set by map_request after interactive feature checks. Repeat those
	// checks before releasing a long-running summary or publishing it.
	interactive_map bool
	prompt_upload bool
	reference_sources []ReferenceSource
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
	h := approved_harness(root, host.path, host.actor, host.approval, mcp)!
	return h.for_principal(host.user)!
}

// Layer the current, verified catalog, active controls, durable history and any
// request-local evidence. No external data is ever written into the FTS cache.
fn (h Harness) view(actor string, evidence Graph) !Graph {
	history := memory_graph(h.root, h.broker.product_id)!
	include_cases := h.broker.permits(actor, 'case.get')
	mut comments := Graph{}
	if h.broker.permits(actor, 'map.view') {
		rows := discussion.list(h.root, h.broker.product_id, h.graph)!
		comments = discussion.context(h.broker.product_id, rows)!
	}
	mut graph := Graph{}
	mut ids := map[string]bool{}
	for part in [h.graph, h.broker.controls, h.security.graph, history, comments, evidence] {
		for node in part.nodes {
			if !include_cases && node.kind == 'case' { continue }
			if node.id in ids { return error('Ambiguous graph node: ' + node.id) }
			ids[node.id] = true
			graph.nodes << node
		}
	}
	for part in [h.graph, h.broker.controls, h.security.graph, history, comments, evidence] {
		for edge in part.edges {
			if edge.from in ids && edge.to in ids { graph.edges << edge }
		}
	}
	return graph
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

pub fn telemetry_report(root string, policy string, user string, trace string) !json2.Any {
	return harness_host(policy).call(root, Operation{ action: 'cli.telemetry', filter_user: user, filter_trace: trace })!
}
