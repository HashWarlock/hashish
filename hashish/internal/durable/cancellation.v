module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_digest }
import json2
import time

// Save a pointer to the terminal commit, never a second copy of a provider
// handle. A crash immediately after COMMIT must leave enough to retry.
fn (hooks GenerationHooks) cancel_intent(snapshot chord.Snapshot, actor string,
	task_id string, action string, reason string) !chord.DeliveryIntent {
	if action !in ['abort', 'fail'] { return chord.DeliveryIntent{} }
	task := stored_task(snapshot, task_id)!
	if !contracts.queue_cancellation('deferred' in task, hooks.cancel_enabled(task), action, reason) {
		return chord.DeliveryIntent{}
	}
	if actor != str_field(task, 'actor') || !valid_digest(str_field(task, 'policyDigest'))
		|| poll_at(task, number(field(task, 'attempt'))!)! <= 0 {
		return error('Invalid cancellation source')
	}
	return chord.DeliveryIntent{ owner: actor, binding: str_field(task, 'policyDigest'), item: task_id }
}

fn cancellation_clock() i64 {
	return time.now().unix_milli()
}

// Called only by the winning writer, after publication. A failed delivery
// cannot change the user's local outcome or make a receipt non-replayable.
fn (hooks GenerationHooks) deliver_cancel(root string, product string, id string,
	intent chord.DeliveryIntent) {
	if intent.item == '' { return }
	deliver_cancel_at(root, product, id, intent, cancellation_clock, hooks) or { return }
}

pub fn reconcile_cancel(root string, product string, actor string, pin string, id string,
	task_id string, hooks GenerationHooks) !bool {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	validate_id(task_id)!
	if !valid_digest(pin) { return error('Invalid cancellation binding') }
	intent := chord.DeliveryIntent{ owner: actor, binding: pin, item: task_id }
	return deliver_cancel_at(root, product, id, intent, cancellation_clock, hooks)!
}

// A prior, committed poll checkpoint is the only source of a provider ID.
// Match it to the exact terminal entry and current task before dispatch.
fn deliver_cancel_at(root string, product string, id string, intent chord.DeliveryIntent,
	clock fn () i64, hooks GenerationHooks) !bool {
	ticket := chord.claim_delivery(root, product, id, intent, clock)!
	if ticket.revision == 0 { return false }
	key := 'task-' + ticket.item
	before := chord.select_at(root, product, id, ticket.revision - 1, [key])!
	prior := stored_task(before, ticket.item)!
	entry_key := 'entry-' + ticket.revision.str()
	current := chord.select_docs(root, product, id, ['summary', key, entry_key])!
	checked_summary(current, product)!
	task := stored_task(current, ticket.item)!
	entry := field(current.docs, entry_key).as_map()
	action := str_field(entry, 'action')
	reason := str_field(task, 'reason')
	terminal := (action == 'abort' && str_field(task, 'status') == 'aborted')
		|| (action == 'fail' && str_field(task, 'status') == 'failed'
			&& str_field(entry, 'reason') == reason)
	same_actor := str_field(prior, 'actor') == intent.owner && str_field(task, 'actor') == intent.owner
		&& str_field(entry, 'actor') == intent.owner
	same_policy := str_field(prior, 'policyDigest') == intent.binding && str_field(task, 'policyDigest') == intent.binding
	same_provider := str_field(prior, 'provider') == str_field(task, 'provider')
		&& str_field(prior, 'modelId') == str_field(task, 'modelId')
	same_task := number(field(entry, 'revision'))! == ticket.revision && str_field(entry, 'taskId') == ticket.item
		&& str_field(task, 'kind') == 'generation' && 'providerRequestId' !in task && 'providerTicket' !in task && 'deferred' !in task
	saved := poll_at(prior, number(field(prior, 'attempt'))!)! > 0
	enabled := contracts.queue_cancellation(saved, hooks.cancel_enabled(prior), action, reason)
	if !contracts.cancellation_source(terminal, same_actor, same_policy, same_provider, same_task,
		saved, enabled) || contracts.lease_window(ticket.fence, clock()) != 1 {
		return false
	}
	accepted := hooks.cancel(prior, ticket.fence)
	ack := chord.acknowledge_delivery(root, product, intent, ticket, accepted, clock)!
	if contracts.handle_retire(accepted, 'providerTicket' in prior, true, ack) {
		hooks.retire(product, id, prior)
	}
	return ack
}

// The private worker sees only a room and task, never the job handle.
pub fn pending_cancel(root string, product string, actor string, pin string, room string) !json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	if room != '' { validate_id(room)! }
	if !valid_digest(pin) { return error('Invalid cancellation binding') }
	item := chord.due_delivery(root, product, actor, pin, room, cancellation_clock())!
	if item.revision == 0 { return json2.Any(map[string]json2.Any{}) }
	validate_id(item.object_id)!
	validate_id(item.item)!
	return json2.Any({
		'id':      json2.Any(item.object_id)
		'taskId':  item.item
		'cleanup': true
	})
}
