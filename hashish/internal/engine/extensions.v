module engine

import hashish.internal.connectors { reconcile }
import hashish.internal.contracts
import hashish.internal.extensions { Manifest }
import hashish.internal.model { ModelDeferred, ModelToolCall, field, str_field, valid_principal }
import hashish.internal.security { outcome_matches }
import hashish.internal.telemetry { metrics }
import json2

// Workers cannot ask the broker for more data. The only implicit inputs
// are the product ID for pulls and the caller's own aggregate for exports.
fn (h Harness) worker_input(host Host, kind string, args map[string]json2.Any) !map[string]json2.Any {
	match kind {
		'tool' { return args }
		'connector' { return {
			'productId': json2.Any(h.broker.product_id)
		} }
		'exporter' { return {
			'metrics': metrics(h.root, host.user, '')!
		} }
		else { return error('Unknown extension kind') }
	}
}

fn (h Harness) invoke_worker(host Host, worker Manifest, args map[string]json2.Any) !json2.Any {
	input := h.worker_input(host, worker.kind, args)!
	action := if worker.kind == 'connector' {
		'connector.' + worker.name + '.pull'
	} else {
		'extension.' + worker.name
	}
	span := host.trace.start(host.actor, action, host.node)!
	output := invoke_model_or_worker(host, worker, input) or {
		span.finish(if err is ModelDeferred || err is ModelToolCall { 'success' } else { 'failure' })!
		return err
	}
	span.finish('success')!
	if worker.kind != 'connector' {
		return output
	}
	// No worker-provided graph, routing or approval is accepted. Apply the
	// same product, schema, size and ownership checks as native connectors.
	records := field(output.as_map(), 'records').as_array()
	delta, updates := reconcile(h.product, records) or { return error('Invalid extension source records') }
	return h.review_report(worker.name, h.review_digest(worker.name, delta), records.len, updates)
}

fn (h Harness) invoke_extension(host Host, operation string, worker Manifest, args map[string]json2.Any) !json2.Any {
	if !contracts.extension_scope(valid_principal(host.user), host.user == host.trace.user, operation, operation == worker.name) {
		return error('Missing approved extension identity')
	}
	tool := if worker.kind == 'connector' { 'catalog.review' } else { operation }
	span := host.trace.start(host.actor, 'tool.' + tool, host.node)!
	result := h.invoke_worker(host, worker, args) or {
		span.finish(if err is ModelDeferred || err is ModelToolCall { 'success' } else { 'failure' })!
		return err
	}
	span.finish('success')!
	return result
}

// The broker still validates the frozen packet on each invocation.
// Only leased polling can supply a keychain-backed job to the worker.
fn invoke_model_or_worker(host Host, worker Manifest, input map[string]json2.Any) !json2.Any {
	if host.model_poll {
		if !host.model_turn { return error('Generation lease required') }
		return worker.poll_job(str_field(input, 'requestId'), str_field(input, 'modelId'), host.private_job, host.preview, host.first_delta, host.stream_observer)!
	}
	return execute_worker(worker, input, host.model_turn, host.preview, host.first_delta, host.stream_observer)!
}

fn execute_worker(worker Manifest, input map[string]json2.Any, inference bool, publish extensions.PublishPreview, first_delta extensions.ObserveDelta, observer extensions.StreamObserver) !json2.Any {
	// Screen the whole packet before the transport can stage a temporary
	// request. Direct calls to an approved model are subject to the same check.
	model_worker := worker.model_interface()
	if model_worker && !outcome_matches('noCredentials', json2.Any(json2.null), input) {
		return error('Model request contains a potential credential')
	}
	if inference { return worker.generate(input, publish, first_delta, observer)! }
	reply := worker.invoke(input)!
	if model_worker && !outcome_matches('noCredentials', json2.Any(json2.null), reply) {
		return error('Model output contains a potential credential')
	}
	return reply
}
