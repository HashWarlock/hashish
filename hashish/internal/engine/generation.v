module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.extensions
import hashish.internal.model { Graph, field, sorted_keys, str_field }
import hashish.internal.schema
import hashish.internal.vroom
import json2
import time

// Provider names resolve only to approved single-step workers. Never accept
// executable paths, model URLs, identities, digests, or packets from clients.
fn (h Harness) model_allowed(actor string, provider string) bool {
	skill := h.broker.skills[provider] or { return false }
	authorized := if _ := h.broker.authorize(actor, provider) { true } else { false }
	return contracts.vroom_provider(authorized, skill.steps.len == 1 && skill.steps[0] == skill.worker.name,
		skill.worker.kind, skill.worker.name.starts_with('ext.model-'), skill.worker.model_interface())
}

fn (h Harness) model_providers(actor string) []json2.Any {
	mut providers := []json2.Any{}
	for name in sorted_keys(h.broker.skills.keys()) {
		if !h.model_allowed(actor, name) { continue }
		providers << json2.Any({
			'name':        json2.Any(name)
			'description': json2.Any(h.broker.skills[name].description)
		})
	}
	return providers
}

// A turn is a snapshot of the conversation *before* its prompt. Replaying
// that exact revision avoids duplicating the prompt or including later edits.
// Catalog facts and reviewed discussion always come from the live product.
fn (h Harness) model_context(actor string, id string, revision int) !json2.Any {
	room := durable.read_context_at(h.root, h.broker.product_id, id, revision, 32768)!
	return vroom.packet(h.view(actor, Graph{})!, room.as_map(), 32768)!
}

fn (h Harness) queue_generation(host Host, args map[string]json2.Any) !json2.Any {
	provider := str_field(args, 'provider')
	if 'retryPolicy' in args || !h.model_allowed(host.actor, provider) {
		return error('Model provider not approved')
	}
	packet := h.model_context(host.actor, str_field(args, 'id'), field(args, 'revision').int())!
	mut submission := args.clone()
	submission['action'] = 'generate'
	submission['contextDigest'] = field(packet.as_map(), 'digest')
	submission['policyDigest'] = h.broker.pin
	retry := h.broker.skills[provider].worker.retry
	if retry.len > 0 { submission['retryPolicy'] = retry }
	return durable.generate(h.root, h.broker.product_id, host.actor + '@' + host.user, submission)!
}

fn (h Harness) verify_release(host Host, id string, task map[string]json2.Any) ! {
	// Inference can outlast a sign-out or an operator revocation. Verify
	// authority again before the reply becomes part of shared history.
	identity := host.identify()!
	user := identity.principal()!
	current := host.open(h.root, false)!
	access := current.grants(user, host.actor)!
	skills := current.map_skills(host.actor, access.workflow_only)
	provider := str_field(task, 'provider')
	allowed := 'vroom.generate' in skills && current.model_allowed(host.actor, provider)
	packet := current.model_context(host.actor, id, field(task, 'inputRevision').int())!
	if !contracts.vroom_publish(user == host.user, host.actor + '@' + user == str_field(task, 'actor'),
		allowed, current.broker.pin == str_field(task, 'policyDigest'),
		str_field(packet.as_map(), 'digest') == str_field(task, 'contextDigest'),
		current.broker.product_id == h.broker.product_id) {
		return error('Model response authorization changed')
	}
}

// The registry pin protects the original approval. Independently compare
// the task snapshot with the approved budget before spending an attempt.
fn same_retry_policy(task map[string]json2.Any, approved map[string]json2.Any) bool {
	if approved.len == 0 { return 'retryPolicy' !in task }
	expected := schema.retry_policy(approved) or { return false }
	actual := schema.retry_policy(field(task, 'retryPolicy')) or { return false }
	return actual == expected
}

// The packet builder can omit even the newest entry when evidence or
// escaped text consumes its byte budget. Never infer an answer from a cut.
fn includes_answer(packet map[string]json2.Any, revision int) bool {
	entries := field(packet, 'entries').as_array()
	if entries.len == 0 || revision < 1 || field(packet, 'revision').int() != revision { return false }
	last := entries.last().as_map()
	return str_field(last, 'role') == 'assistant' && field(last, 'revision').int() == revision
		&& 'sourceId' !in last && str_field(last, 'message') != ''
}

fn (h Harness) run_generation(host Host, id string, task_id string, info map[string]json2.Any) !json2.Any {
	product := h.broker.product_id
	actor := host.actor + '@' + host.user
	provider := str_field(info, 'provider')
	if str_field(info, 'actor') != actor || !h.model_allowed(host.actor, provider) {
		return error('Generation unavailable')
	}
	if 'waitingFor' in info {
		ready := field(info, 'readyRevision').int()
		if ready <= 0 { return error('Vroom follow-up waiting for an answer') }
		if !same_retry_policy(info, h.broker.skills[provider].worker.retry)
			|| str_field(info, 'policyDigest') != h.broker.pin {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Generation policy changed')
		}
		// Check the original packet against the current catalog before
		// advancing the conversation cut to the predecessor's answer.
		original := h.model_context(host.actor, id, field(info, 'inputRevision').int()) or {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Original generation context unavailable')
		}
		if str_field(original.as_map(), 'digest') != str_field(info, 'contextDigest') {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Generation context changed')
		}
		packet := h.model_context(host.actor, id, ready) or {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Follow-up context unavailable')
		}
		if !includes_answer(packet.as_map(), ready) {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Preceding answer exceeds the context budget')
		}
		mut release := info.clone()
		release['inputRevision'] = ready
		release['contextDigest'] = field(packet.as_map(), 'digest')
		h.verify_release(host, id, release)!
		durable.place_follow_up(h.root, product, actor, id, info, str_field(release, 'contextDigest'))!
	}
	task := durable.claim(h.root, product, actor, id, task_id)!.as_map()
	lease := str_field(task, 'lease')
	if str_field(task, 'status') == 'running' && lease != '' {
		packet := h.model_context(host.actor, id, field(task, 'inputRevision').int()) or {
			durable.fail(h.root, product, actor, id, task_id, lease, false)!
			return error('Generation context unavailable')
		}
		if str_field(task, 'kind') != 'generation' || str_field(task, 'provider') != provider
			|| !same_retry_policy(task, h.broker.skills[provider].worker.retry)
			|| str_field(task, 'policyDigest') != h.broker.pin
			|| str_field(task, 'contextDigest') != str_field(packet.as_map(), 'digest') {
			durable.fail(h.root, product, actor, id, task_id, lease, false)!
			return error('Generation context or policy changed')
		}
		span := host.trace.start(host.actor, 'vroom.inference', '')!
		// The stream invokes this callback serially. Measure the first
		// committed preview per attempt, not the first unverified byte.
		timer := time.new_stopwatch()
		mut seen := false
		publish := fn [h, host, task, product, actor, id, task_id, lease, timer, mut seen] (model_name string, text string) ! {
			progress := host.trace.start(host.actor, 'vroom.preview', '')!
			h.verify_release(host, id, task) or {
				progress.finish('denied')!
				return err
			}
			durable.preview(h.root, product, actor, id, task_id, lease, model_name, text) or {
				progress.finish('failure')!
				return err
			}
			if !seen {
				seen = true
				host.trace.event(host.actor, 'vroom.first_preview', '', 'success', timer)!
			}
			progress.finish('success')!
		}
		reply := h.invoke(Host{ ...host, model_turn: true, preview: publish }, provider, {
			'requestId': json2.Any(task_id)
			'prompt':    field(task, 'prompt')
			'context':   packet
		}) or {
			// A rejected prefix is terminal, even if a subsequent check
			// would pass. A transport failure may still be retried.
			if err is extensions.PreviewDenied {
				span.finish('denied')!
				durable.fail(h.root, product, actor, id, task_id, lease, false)!
				return error('Generation preview withheld')
			}
			h.verify_release(host, id, task) or {
				span.finish('denied')!
				durable.fail(h.root, product, actor, id, task_id, lease, false)!
				return error('Generation response withheld')
			}
			span.finish('failure')!
			if err is extensions.ModelFailure {
				durable.model_failed(h.root, product, actor, id, task_id, lease, err.http_status,
					err.interrupted)!
			} else if 'retryPolicy' in task {
				// An invalid output, failed digest check or unknown worker
				// failure is not a provider signal to spend another attempt.
				durable.model_failed(h.root, product, actor, id, task_id, lease, 0, false)!
			} else {
				durable.fail(h.root, product, actor, id, task_id, lease, true)!
			}
			return error('Generation worker did not return a valid response')
		}
		h.verify_release(host, id, task) or {
			span.finish('denied')!
			durable.fail(h.root, product, actor, id, task_id, lease, false)!
			return error('Generation response withheld')
		}
		durable.respond(h.root, product, actor, id, task_id, lease, reply.as_map()) or {
			span.finish('failure')!
			durable.fail(h.root, product, actor, id, task_id, lease, false)!
			return error('Generation response rejected')
		}
		span.finish('success')!
	}
	return durable.read(h.root, product, id)!
}
