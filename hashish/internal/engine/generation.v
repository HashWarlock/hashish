module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.extensions
import hashish.internal.model { Graph, ModelDeferred, ModelFailure, field, sorted_keys, str_field, strings_any, valid_model_id }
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
		skill := h.broker.skills[name]
		mut item := {
			'name':        json2.Any(name)
			'description': json2.Any(skill.description)
		}
		if skill.worker.allow_auto_compact { item['allowAutoCompact'] = true }
		if skill.worker.compaction.reserve > 0 { item['compaction'] = pressure_offer(skill.worker) }
		if skill.worker.budgets.len > 0 { item['compactionPolicies'] = budget_offers(skill.worker) }
		if skill.worker.allow_tool_search { item['allowToolSearch'] = true }
		if skill.worker.max_tool_calls > 0 { item['maxToolCalls'] = skill.worker.max_tool_calls }
		if skill.worker.model_ids.len > 0 { item['modelIds'] = strings_any(skill.worker.model_ids) }
		if skill.worker.thinking_levels.len > 0 {
			mut levels := map[string]json2.Any{}
			for id in skill.worker.model_ids {
				levels[id] = strings_any(skill.worker.thinking_levels[id])
			}
			item['thinkingLevels'] = levels
		}
		if skill.worker.prompt_cache.enabled { item['promptCache'] = skill.worker.cache_offer() }
		providers << json2.Any(item)
	}
	return providers
}

// A turn is a snapshot of the conversation *before* its prompt. Replaying
// that exact revision avoids duplicating the prompt or including later edits.
// Catalog facts and reviewed discussion always come from the live product.
fn (h Harness) model_context(host Host, id string, revision int, source map[string]json2.Any) !json2.Any {
	room := if 'overflowInputRevision' in source {
		durable.resumed_context(h.root, h.broker.product_id, id, revision, source)!
	} else {
		durable.read_context_at(h.root, h.broker.product_id, id, revision, 32768)!
	}
	if 'attachments' in source || 'includeTools' in source {
		source_revision := durable.generation_source_revision(revision, source)!
		return h.context_with_sources(host, room.as_map(), source_revision, source, 32768)!
	}
	return vroom.packet(h.view(host.actor, Graph{})!, room.as_map(), 32768)!
}

fn (h Harness) queue_generation(host Host, args map[string]json2.Any) !json2.Any {
	provider := str_field(args, 'provider')
	model_id := str_field(args, 'modelId')
	model.discovery_requested(args)!
	if ('toolCallLimit' in args && 'allowToolCalls' !in args)
		|| ('allowToolCalls' in args && ('includeTools' !in args || field(args, 'allowToolCalls') != json2.Any(true))) {
		return error('Model catalog reads require explicit tool selection')
	}
	if 'retryPolicy' in args || 'maxPolls' in args || ('modelId' in args && !valid_model_id(model_id))
		|| !h.approved_model(host.actor, turn_choice(args)) {
		return error('Model provider not approved')
	}
	if 'autoCompact' in args {
		return h.auto_compact(host, args)!
	}
	if 'attachments' in args {
		h.require_attachment_access(host, h.map_skills(host.actor, false), true)!
	}
	worker := h.broker.skills[provider].worker
	if 'retainToolResults' in args && !worker.allow_auto_compact {
		return error('Catalog recovery requires an approved compaction policy')
	}
	h.check_pressure(worker, str_field(args, 'id'), field(args, 'revision').int(), args)!
	packet := h.model_context(host, str_field(args, 'id'), field(args, 'revision').int(), args)!
	mut submission := args.clone()
	submission['action'] = 'generate'
	submission['contextDigest'] = field(packet.as_map(), 'digest')
	submission['policyDigest'] = h.broker.pin
	if worker.retry.len > 0 { submission['retryPolicy'] = worker.retry }
	if worker.max_polls > 0 { submission['maxPolls'] = worker.max_polls }
	if 'onOverflow' in submission {
		hooks := h.automatic_hooks(host, turn_choice(submission), str_field(args, 'id'), field(args, 'revision').int())!
		return durable.generate_with_overflow(h.root, h.broker.product_id, host.actor + '@' + host.user,
			submission, hooks)!
	}
	if 'includeTools' in args {
		return durable.generate_checked(h.root, h.broker.product_id, host.actor + '@' + host.user,
			submission, fn [h, host] () ! { h.recheck_tool_access(host)! })!
	}
	if 'attachments' in args {
		return durable.generate_checked(h.root, h.broker.product_id, host.actor + '@' + host.user,
			submission, fn [h, host] () ! { h.recheck_attachment_access(host, true)! })!
	}
	return durable.generate(h.root, h.broker.product_id, host.actor + '@' + host.user, submission)!
}

fn (h Harness) verify_release(host Host, id string, task map[string]json2.Any) ! {
	if !h.current_request(host, id, task)! { return error('Generation input or policy changed') }
}

// Errors leave a sleeping request untouched. Only a verified, authorized
// owner may retire work after a permanent policy or context mismatch.
fn (h Harness) current_request(host Host, id string, task map[string]json2.Any) !bool {
	// Inference can outlast a sign-out or an operator revocation. Verify
	// authority again before the reply becomes part of shared history.
	identity := host.identify()!
	user := identity.principal()!
	current := host.open(h.root, false)!
	access := current.grants(user, host.actor)!
	skills := current.map_skills(host.actor, access.workflow_only)
	allowed := 'vroom.generate' in skills && current.approved_model(host.actor, turn_choice(task))
	if !allowed || user != host.user || host.actor + '@' + user != str_field(task, 'actor')
		|| current.broker.product_id != h.broker.product_id || current.broker.pin != h.broker.pin
		|| !current.broker.same_role_scope(h.broker) {
		return error('Model response authorization changed')
	}
	if 'includeTools' in task { current.require_tool_access(host, skills)! }
	if 'attachments' in task { current.require_attachment_access(host, skills, true)! }
	packet := current.model_context(host, id, field(task, 'inputRevision').int(), task) or {
		if err is DiscoveryChanged { return false }
		return err
	}
	return contracts.vroom_publish(user == host.user, host.actor + '@' + user == str_field(task, 'actor'),
		allowed, current.broker.pin == str_field(task, 'policyDigest'),
		str_field(packet.as_map(), 'digest') == str_field(task, 'contextDigest'),
		current.broker.product_id == h.broker.product_id)
}

// The registry pin protects the original approval. Independently compare
// the task snapshot with the approved budget before spending an attempt.
fn same_retry_policy(task map[string]json2.Any, approved map[string]json2.Any) bool {
	if approved.len == 0 { return 'retryPolicy' !in task }
	expected := schema.retry_policy(approved) or { return false }
	actual := schema.retry_policy(field(task, 'retryPolicy')) or { return false }
	return actual == expected
}

fn same_poll_policy(task map[string]json2.Any, approved int) bool {
	if approved == 0 { return 'maxPolls' !in task && 'deferred' !in task }
	limit, invalid := schema.schema_integer(field(task, 'maxPolls'))
	return invalid == 0 && limit == approved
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

fn includes_boundary(packet map[string]json2.Any, task map[string]json2.Any, ready int) bool {
	if 'readyReset' !in task { return includes_answer(packet, ready) }
	if ready < 3 || field(packet, 'entries') !is []json2.Any || 'omittedEntries' !in packet { return false }
	entries := field(packet, 'entries').as_array()
	kind := str_field(task, 'readyReset')
	note := if entries.len == 1 { entries[0].as_map() } else { map[string]json2.Any{} }
	return contracts.reset_input(kind == 'handoff',
		kind in ['empty', 'handoff'] && field(packet, 'revision').int() == ready
		&& field(packet, 'omittedEntries').int() == 0, entries.len,
		'sourceId' !in note && str_field(note, 'role') == 'user' && str_field(note, 'message') != '',
		field(note, 'revision').int() == ready)
}

struct ApprovedRejection {
	Error
}

fn (_ ApprovedRejection) msg() string { return 'Generation requires the approved overflow review' }

// A successful answer (including a short length stop) never enters this
// path. A fresh worker may reopen the failed checkpoint after a crash.
fn (h Harness) run_generation(host Host, id string, task_id string, info map[string]json2.Any) !json2.Any {
	if 'onOverflow' !in info { return h.generation_attempt(host, id, task_id, info)! }
	if str_field(info, 'status') != 'failed' || 'overflowReview' !in info {
		result := h.generation_attempt(host, id, task_id, info) or {
			if err is ApprovedRejection { return h.recover_once(host, id, task_id, info)! }
			return err
		}
		return result
	}
	return h.recover_once(host, id, task_id, info)!
}

fn (h Harness) recover_once(host Host, id string, task_id string, info map[string]json2.Any) !json2.Any {
	actor := host.actor + '@' + host.user
	if str_field(info, 'actor') != actor || !h.approved_model(host.actor, turn_choice(info)) {
		return error('Overflow recovery unavailable')
	}
	product := h.broker.product_id
	hooks := h.automatic_hooks(host, turn_choice(info), id, field(info, 'inputRevision').int())!
	span := host.trace.start(host.actor, 'vroom.resume_overflow', '')!
	durable.recover_approved(h.root, product, actor, id, task_id, hooks) or {
		span.finish('failure')!
		return error('Overflow recovery unavailable')
	}
	span.finish('success')!
	resumed := durable.task_info(h.root, product, id, task_id)!.as_map()
	// This is the only continuation. A second rejection ends the task.
	return h.generation_attempt(host, id, task_id, resumed)!
}

fn (h Harness) generation_attempt(host Host, id string, task_id string, info map[string]json2.Any) !json2.Any {
	product := h.broker.product_id
	actor := host.actor + '@' + host.user
	choice := turn_choice(info)
	provider := choice.provider
	model_id := choice.model_id
	if str_field(info, 'actor') != actor || !h.approved_model(host.actor, choice) {
		return error('Generation unavailable')
	}
	if 'waitingFor' in info {
		ready := field(info, 'readyRevision').int()
		if ready <= 0 { return error('Vroom follow-up waiting for an answer') }
		if !same_retry_policy(info, h.broker.skills[provider].worker.retry)
			|| !same_poll_policy(info, h.broker.skills[provider].worker.max_polls)
			|| str_field(info, 'policyDigest') != h.broker.pin {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Generation policy changed')
		}
		// Check the original packet against the current catalog before
		// advancing the conversation cut to the approved answer or reset.
		original := h.model_context(host, id, field(info, 'inputRevision').int(), info) or {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Original generation context unavailable')
		}
		if str_field(original.as_map(), 'digest') != str_field(info, 'contextDigest') {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Generation context changed')
		}
		// A follow-up is the only turn whose authorized input revision can
		// advance. Validate the exact boundary before publishing this prompt.
		h.check_pressure(h.broker.skills[provider].worker, id, ready, info) or {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return err
		}
		packet := h.model_context(host, id, ready, info) or {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Follow-up context unavailable')
		}
		if !includes_boundary(packet.as_map(), info, ready) {
			durable.decline_follow_up(h.root, product, actor, id, info)!
			return error('Preceding answer exceeds the context budget')
		}
		mut release := info.clone()
		release['inputRevision'] = ready
		release['contextDigest'] = field(packet.as_map(), 'digest')
		h.verify_release(host, id, release)!
		durable.place_follow_up(h.root, product, actor, id, info, str_field(release, 'contextDigest'))!
	}
	hooks := h.generation_hooks(host, id)
	task := durable.claim(h.root, product, actor, id, task_id, hooks)!.as_map()
	lease := str_field(task, 'lease')
	if str_field(task, 'status') == 'running' && lease != '' {
		mut phase := h.room_phase(host, .request, id, task_id, task)
		packet := h.model_context(host, id, field(task, 'inputRevision').int(), task) or {
			phase.fail(false)!
			return error('Generation context unavailable')
		}
		if str_field(task, 'kind') != 'generation' || turn_choice(task) != choice
			|| !same_retry_policy(task, h.broker.skills[provider].worker.retry)
			|| !same_poll_policy(task, h.broker.skills[provider].worker.max_polls)
			|| str_field(task, 'policyDigest') != h.broker.pin
			|| str_field(task, 'contextDigest') != str_field(packet.as_map(), 'digest') {
			phase.fail(false)!
			return error('Generation context or policy changed')
		}
		polling := 'deferred' in task
		// The keychain may have locked since admission. Leave the lease
		// recoverable and recheck both approval and time after loading.
		stored := if polling {
			restore_job(product, id, task, h.broker.skills[provider].worker) or {
				return error('Deferred job unavailable under the current OS login')
			}
		} else { '' }
		request_id := if 'maxPolls' in task { str_field(task, 'providerRequestId') }
			else if 'allowToolCalls' in task { str_field(task, 'toolRequestId') }
			else if 'resumeRequestId' in task { str_field(task, 'resumeRequestId') }
			else { task_id }
		if 'attachments' in task || 'includeTools' in task || model_id != '' || 'maxPolls' in task || str_field(info, 'status') == 'sleeping' || 'resumeRequestId' in task {
			h.verify_release(host, id, task) or {
				phase.fail(false)!
				return error('Generation worker authorization changed')
			}
			durable.check_generation_lease(h.root, product, actor, id, task_id, lease) or {
				phase.record_abort()!
				return err
			}
		}
		span := host.trace.start(host.actor, if polling { 'vroom.poll' } else { 'vroom.inference' }, '')!
		// The stream invokes this callback serially. Measure the first
		// committed preview per attempt, not the first unverified byte.
		timer := time.new_stopwatch()
		mut timings := phase.stream
		first_delta := fn [timer, mut timings] () { timings.delta(timer) }
		publish := fn [h, host, task, product, actor, id, task_id, lease, timer, mut timings] (model_name string, text string) ! {
			if 'allowToolCalls' in task { return error('Catalog reads require a nonstreaming model') }
			progress := host.trace.start(host.actor, 'vroom.preview', '')!
			h.verify_release(host, id, task) or {
				progress.finish('denied')!
				return err
			}
			durable.preview(h.root, product, actor, id, task_id, lease, model_name, text) or {
				progress.finish('failure')!
				return err
			}
			timings.preview(timer)
			progress.finish('success')!
		}
		mut input := {
			'requestId': json2.Any(request_id)
			'prompt':    field(task, 'prompt')
			'context':   packet
		}
		if model_id != '' { input['modelId'] = model_id }
		if choice.run_thinking != '' { input['thinkingLevel'] = choice.run_thinking }
		thinking := fn [h, host, id, task, product, actor, task_id, lease] () ! {
			h.verify_release(host, id, task)!
			durable.preview_thinking(h.root, product, actor, id, task_id, lease)!
		}
		// Argument checkpoints stay separate from public preview timing.
		observer := if 'allowToolCalls' in task {
			extensions.StreamObserver{
				thinking: thinking
				arguments: fn [h, host, id, task, product, actor, task_id, lease] (request string, p model.ToolPrefix) ! {
					h.check_catalog_turn(host, id, task)!
					durable.preview_tool(h.root, product, actor, id, task_id, lease, request, p)!
				}
			}
		} else {
			extensions.StreamObserver{
				thinking: thinking
				finish: fn [mut timings] (count int, ms i64) { timings.observe(count, ms) }
			}
		}
		worker_host := Host{
			...host
			model_turn: true
			model_poll: polling
			private_job: stored
			preview: publish
			first_delta: first_delta
			stream_observer: observer
		}
		reply := h.generation_reply(worker_host, id, task, input, mut phase) or {
			// A rejected prefix is terminal, even if a subsequent check
			// would pass. A transport failure may still be retried.
			if err is CatalogReset {
				span.finish('success')!
				phase.record(durable.task_info(h.root, product, id, task_id)!)!
				return durable.read(h.root, product, id)!
			}
			if err is extensions.PreviewDenied {
				span.finish('denied')!
				phase.fail(false)!
				return error('Generation preview withheld')
			}
			h.verify_release(host, id, task) or {
				span.finish('denied')!
				phase.fail(false)!
				return error('Generation response withheld')
			}
			if err is ModelDeferred {
				timings.wait_for_poll()
				saved := h.save_deferred(host, id, task, err, hooks) or {
					span.finish('failure')!
					phase.fail(false)!
					return error('Generation deferral rejected')
				}
				phase.record(saved)!
				span.finish(if str_field(saved.as_map(), 'status') == 'pending' { 'success' } else { 'failure' })!
				return durable.read(h.root, product, id)!
			}
			span.finish('failure')!
			if err is ModelFailure {
				if err.interrupted { timings.interrupt() }
				phase.model_failed(err, hooks)!
				if err.context_overflow && 'onOverflow' in task && 'resumeRequestId' !in task {
					return ApprovedRejection{}
				}
			} else if 'allowToolCalls' in task {
				phase.fail(false)!
			} else if 'retryPolicy' in task {
				// An invalid output, failed digest check or unknown worker
				// failure is not a provider signal to spend another attempt.
				phase.model_failed(ModelFailure{}, hooks)!
			} else {
				phase.fail(true)!
			}
			return error('Generation worker did not return a valid response')
		}
		h.verify_release(host, id, task) or {
			span.finish('denied')!
			phase.fail(false)!
			return error('Generation response withheld')
		}
		worker := h.broker.skills[provider].worker
		settled := durable.respond_in_window(h.root, product, actor, id, task_id, lease,
			reply.as_map(), worker.context_window, max_output_tokens: worker.max_output_tokens, hooks: hooks) or {
			span.finish('failure')!
			phase.fail(false)!
			return error('Generation response rejected')
		}
		phase.record(settled)!
		span.finish('success')!
	}
	return durable.read(h.root, product, id)!
}
