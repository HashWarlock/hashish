module engine

import crypto.sha256
import hashish.internal.durable
import hashish.internal.extensions
import hashish.internal.keystore
import hashish.internal.model { ModelDeferred, str_field, valid_digest, valid_uuid }
import json2
import rand

// A random slot belongs to exactly this room, approval and model request.
// Include both actor and policy even if users share one OS login. Registry
// pinning covers the reviewed executable digest and API name.
fn job_scope(product string, room string, task map[string]json2.Any, slot string) !string {
	request := str_field(task, 'providerRequestId')
	owner := str_field(task, 'actor')
	pin := str_field(task, 'policyDigest')
	provider := str_field(task, 'provider')
	model_id := str_field(task, 'modelId')
	id := str_field(task, 'id')
	if !valid_uuid(slot) || !valid_uuid(request) || !valid_uuid(room) || !valid_uuid(id)
		|| product == '' || owner == '' || !valid_digest(pin) || provider == '' || model_id == '' {
		return error('Invalid private job binding')
	}
	return sha256.hexhash(json2.encode([product, room, owner, pin, provider, model_id, id, request, slot]))
}

fn retire_job(product string, room string, task map[string]json2.Any) {
	scope := job_scope(product, room, task, str_field(task, 'providerTicket')) or { return }
	// A locked vault after commit must not undo a published answer.
	keystore.erase_job(scope) or {}
}

fn restore_job(product string, room string, task map[string]json2.Any, worker extensions.Manifest) !string {
	if worker.deferred_api == '' && 'providerTicket' !in task { return '' }
	if worker.deferred_api == '' || 'deferred' !in task { return error('Deferred job mode changed') }
	scope := job_scope(product, room, task, str_field(task, 'providerTicket'))!
	stored := keystore.load_job(scope)!
	worker.check_job(stored, str_field(task, 'modelId'))!
	return stored
}

// Stage in a fresh slot before publishing its private reference. A losing
// lease must never overwrite or erase the winner's original credential.
fn (h Harness) save_deferred(host Host, room string, task map[string]json2.Any,
	wait ModelDeferred, hooks durable.GenerationHooks) !json2.Any {
	product := h.broker.product_id
	actor := host.actor + '@' + host.user
	id := str_field(task, 'id')
	lease := str_field(task, 'lease')
	worker := h.broker.skills[str_field(task, 'provider')].worker
	if worker.deferred_api == '' && wait.private_job == '' {
		return durable.defer_generation(h.root, product, actor, room, id, lease, wait.poll_after_ms, hooks)!
	}
	worker.check_job(wait.private_job, str_field(task, 'modelId'))!
	slot := rand.uuid_v4()
	scope := job_scope(product, room, task, slot)!
	keystore.store_job(scope, wait.private_job)!
	mut live := false
	defer {
		if !live { keystore.erase_job(scope) or {} }
	}
	h.verify_release(host, room, task)!
	saved := durable.defer_with_ticket(h.root, product, actor, room, id, lease, wait.poll_after_ms, slot, hooks)!
	live = str_field(saved.as_map(), 'providerTicket') == slot
	return saved
}
