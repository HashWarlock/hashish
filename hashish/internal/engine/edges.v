module engine

import hashish.internal.messaging
import hashish.internal.model { field, str_field }
import hashish.internal.routing
import hashish.internal.workflow { workflow_value }
import json2
import time

// One inbox per invocation. A reviewed destination has at most one sender.
struct WorkflowRun {
	name string
mut:
	routes routing.Run
	inbox  map[string]messaging.EdgeMessage
}

fn (run WorkflowRun) address(trace string, pin string, edge routing.Edge) messaging.Address {
	return messaging.Address{
		trace_id:       trace
		correlation_id: trace + '.' + edge.source
		workflow_id:    run.name
		edge_id:        edge.id
		source_node:    edge.source
		target_node:    edge.target
		policy_digest:  pin
	}
}

// Snapshot only the selected fields immediately after source approval.
// The message stays private until the destination's dependencies pass.
fn (mut run WorkflowRun) record(host Host, pin string, id string, data json2.Any) ! {
	timer := time.new_stopwatch()
	trace := host.trace
	edge := run.routes.record(id, data) or {
		trace.event(host.actor, 'edge.failed', id, 'failure', timer)!
		return err
	}
	if edge.id == '' { return }
	mut payload := map[string]json2.Any{}
	for key, member in edge.bindings {
		payload[key] = field(data.as_map(), member)
	}
	address := run.address(trace.id, pin, edge)
	run.inbox[edge.target] = messaging.create(address, edge.fields, payload) or {
		trace.event(host.actor, 'edge.failed', edge.id, 'failure', timer)!
		return err
	}
	trace.event(host.actor, 'edge.created', edge.id, 'success', timer)!
}

// An explicit edge replaces the target's entire input. No missing or invalid
// message can fall back to resolving the original argument paths.
fn (h Harness) worker_arguments(host Host, node map[string]json2.Any, results map[string]json2.Any,
	mut run WorkflowRun) !map[string]json2.Any {
	id := str_field(node, 'id')
	edge := run.routes.incoming(id) or {
		mut args := map[string]json2.Any{}
		for key, path in field(node, 'args').as_map() {
			args[key] = workflow_value(results, path.str())!
		}
		return args
	}
	trace := host.trace
	timer := time.new_stopwatch()
	msg := run.inbox[id] or {
		trace.event(host.actor, 'edge.failed', edge.id, 'failure', timer)!
		return error('Missing workflow message')
	}
	args := msg.deliver(run.address(trace.id, host.approval, edge), edge.fields) or {
		trace.event(host.actor, 'edge.failed', edge.id, 'failure', timer)!
		return err
	}
	trace.event(host.actor, 'edge.validated', edge.id, 'success', timer)!
	agent := str_field(node, 'agent')
	skill := str_field(node, 'skill')
	destination := h.broker.authorize(agent, skill) or {
		trace.event(host.actor, 'edge.denied', edge.id, 'denied', timer)!
		return err
	}
	destination.validate_args(args) or {
		trace.event(host.actor, 'edge.failed', edge.id, 'failure', timer)!
		return error('Invalid edge destination arguments')
	}
	trace.event(host.actor, 'edge.authorized', edge.id, 'success', timer)!
	run.routes.accept(edge, id, agent, skill) or {
		trace.event(host.actor, 'edge.denied', edge.id, 'denied', timer)!
		return err
	}
	run.inbox.delete(id)
	trace.event(host.actor, 'edge.routed', edge.id, 'success', timer)!
	trace.event(agent, 'edge.delivered', edge.id, 'success', timer)!
	return args
}
