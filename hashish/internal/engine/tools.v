module engine

import hashish.internal.connectors { connector_publish, connector_pull, reconcile }
import hashish.internal.context as productcontext
import hashish.internal.contracts
import hashish.internal.memory { memory_tool }
import hashish.internal.model { Graph, digest, field, string_list, strings_any }
import json2
import time

// Bind a publication to exactly the reviewed evidence, routing, policy, backend
// and full catalog. The approval comes from the operator, never tool arguments.
fn (h Harness) review_digest(backend string, evidence Graph) string {
	return digest(strings_any([h.broker.pin, backend, digest(h.product), evidence.digest]))
}

// Labels come only from a granted skill. Record the tool and the nested remote
// operation independently so a driver failure is visible in the same trace.
fn (h Harness) pull(host Host, backend string) ![]json2.Any {
	span := host.trace.start(host.actor, 'connector.' + backend + '.pull', host.node)!
	records := connector_pull(backend, h.broker.product_id) or {
		span.finish('failure')!
		return err
	}
	span.finish('success')!
	return records
}

fn (h Harness) publish(host Host, backend string, updates []json2.Any) !json2.Any {
	span := host.trace.start(host.actor, 'connector.' + backend + '.publish', host.node)!
	result := connector_publish(backend, h.broker.product_id, h.product, updates) or {
		span.finish('failure')!
		return err
	}
	span.finish('success')!
	return result
}

fn (h Harness) review(host Host, tool string, backend string, args map[string]json2.Any) !(Graph, []json2.Any, int) {
	records := if tool == 'catalog.compare' {
		field(args, 'records').as_array()
	} else {
		h.pull(host, backend)!
	}
	delta, updates := reconcile(h.product, records)!
	return delta, updates, records.len
}

fn (h Harness) review_report(backend string, fingerprint string, count int, updates []json2.Any) json2.Any {
	return {
		'reviewDigest': json2.Any(fingerprint)
		'productId':    h.broker.product_id
		'backend':      backend
		'recordCount':  count
		'updates':      json2.Any(updates)
	}
}

fn (h Harness) invoke(host Host, name string, args map[string]json2.Any) !json2.Any {
	skill := h.broker.authorize(host.actor, name)!
	skill.validate_args(args)!
	first := skill.steps.first()
	if skill.worker.name != '' {
		return h.invoke_extension(host, first, skill.worker, args)!
	}
	last := skill.steps.last()
	mut input := args.clone()
	mut evidence := Graph{}
	if first in ['catalog.compare', 'catalog.review'] {
		if last == 'catalog.publish' && host.publish == '' {
			host.trace.event(host.actor, 'tool.catalog.publish', host.node, 'denied', time.new_stopwatch())!
			return error('Publishing needs a reviewed HASHSTACK_PUBLISH_SHA256')
		}
		review := host.trace.start(host.actor, 'tool.' + first, host.node)!
		delta, updates, count := h.review(host, first, skill.backend, args) or {
			review.finish('failure')!
			return err
		}
		input.delete('records')
		fingerprint := h.review_digest(skill.backend, delta)
		review.finish('success')!
		if last == 'catalog.publish' {
			if !contracts.publication_allowed(first, skill.backend, host.publish, host.publish == fingerprint) {
				host.trace.event(host.actor, 'tool.catalog.publish', host.node, 'denied', time.new_stopwatch())!
				return error('Review digest mismatch. Review current catalog and source records.')
			}
			span := host.trace.start(host.actor, 'tool.catalog.publish', host.node)!
			receipt := h.publish(host, skill.backend, updates) or {
				span.finish('failure')!
				return err
			}
			span.finish('success')!
			return receipt
		}
		if first == last {
			return h.review_report(skill.backend, fingerprint, count, updates)
		}
		evidence = delta
	}
	span := host.trace.start(host.actor, 'tool.' + last, host.node)!
	result := h.local_tool(host, last, input, evidence) or {
		span.finish('failure')!
		return err
	}
	span.finish('success')!
	return result
}

fn (h Harness) local_tool(host Host, tool string, input map[string]json2.Any, evidence Graph) !json2.Any {
	if tool.starts_with('context.') {
		return productcontext.context_tool(h.view(host.actor, evidence)!, tool, input)!
	}
	if tool.starts_with('vroom.') {
		return h.vroom_tool(host, tool, input)!
	}
	if tool.starts_with('map.') {
		return h.map_tool(host, tool, input)!
	}
	if 'links' in input {
		graph := h.view(host.actor, Graph{})!
		for link in string_list(input, 'links') {
			if !graph.nodes.any(it.id == link && it.kind != 'comment') { return error('Unknown link: ' + link) }
		}
	}
	actor := if host.user == '' { host.actor } else { host.actor + '@' + host.user }
	return memory_tool(h.root, h.broker.product_id, actor, tool, input)!
}
