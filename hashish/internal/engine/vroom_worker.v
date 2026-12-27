module engine

import hashish.internal.durable
import hashish.internal.model { field, str_field }
import json2
import time

// Discovery is private to the foreground scheduler. Neither a product path
// nor a principal can be supplied by a queued task or the browser.
fn (h Harness) pending_turns(host Host, access UserAccess, room string) !json2.Any {
	skills := h.map_skills(host.actor, access.workflow_only)
	if 'vroom.run' !in skills { return error('Vroom worker access denied') }
	product := h.broker.product_id
	actor := host.actor + '@' + host.user
	mut providers := []string{}
	mut cleanup := false
	if 'vroom.generate' in skills {
		for item in h.model_providers(host.actor) {
			provider := str_field(item.as_map(), 'name')
			worker := h.broker.skills[provider].worker
			if worker.cancel_deferred { cleanup = true }
			if worker.model_ids.len == 0 { providers << provider }
			for id in worker.model_ids {
				if worker.thinking_levels.len == 0 {
					providers << durable.queue_model(provider, id)
					continue
				}
				mask := thinking_mask(worker.thinking_levels[id])
				for asked in model.thinking_levels {
					effective := effective_thinking(asked, mask)
					if effective != '' {
						providers << durable.queue_choice(provider, id, asked, effective)
					}
				}
			}
		}
	}
	mut ready := []json2.Any{}
	// Reserve at most one slot for outstanding cleanup. A provider outage
	// must not monopolize the scheduler or consume a generation attempt.
	if cleanup {
		item := durable.pending_cancel(h.root, product, actor, h.broker.pin, room)!
		if item.as_map().len > 0 { ready << item }
	}
	limit := 8 - ready.len
	candidates := if room == '' {
		durable.pending_for(h.root, product, actor, limit, providers, pin: h.broker.pin)!
	} else {
		durable.pending_in_room(h.root, product, actor, room, limit, providers, pin: h.broker.pin)!
	}
	for candidate in candidates {
		row := candidate.as_map()
		ready << json2.Any({
			'id':     field(row, 'id')
			'taskId': field(row, 'taskId')
		})
	}
	return json2.Any(ready)
}

fn scan_turns(source MapSource, room string) ![]json2.Any {
	return source.host.call(source.root, Operation{
		action: 'vroom.scan'
		request: {
			'product': json2.Any(source.product)
			'room': json2.Any(room)
		}
	})!.as_array()
}

// Reopen each task through the same signed-in broker path as an explicit
// resume. A concurrent claimant may win. A failed attempt never causes an
// immediate retry of that same task within this round.
enum TurnOutcome {
	completed
	cancelled
	deferred
	failed
}

fn run_candidate(source MapSource, item json2.Any) TurnOutcome {
	if field(item.as_map(), 'cleanup') == json2.Any(true) {
		source.host.call(source.root, Operation{
			action: 'vroom.reconcile'
			request: {
				'product': json2.Any(source.product)
				'room':    field(item.as_map(), 'id')
				'taskId':  field(item.as_map(), 'taskId')
			}
		}) or { return .failed }
		return .cancelled
	}
	room := source.host.call(source.root, Operation{
		action: 'vroom.cli'
		request: {
			'product': json2.Any(source.product)
			'tool': json2.Any('vroom.run')
			'args': item
		}
	}) or { return .failed }
	task_id := str_field(item.as_map(), 'taskId')
	tasks := field(room.as_map(), 'tasks').as_array()
	for raw in tasks {
		task := raw.as_map()
		if str_field(task, 'id') != task_id { continue }
		if str_field(task, 'status') == 'completed' { return .completed }
		if str_field(task, 'status') == 'pending' && 'deferred' in task { return .deferred }
	}
	return .failed
}

fn drain_turns(source MapSource) !json2.Any {
	candidates := scan_turns(source, '')!
	mut completed := 0
	mut cancelled := 0
	mut deferred := 0
	for item in candidates {
		match run_candidate(source, item) {
			.completed { completed++ }
			.cancelled { cancelled++ }
			.deferred { deferred++ }
			.failed {}
		}
	}
	mut totals := {
		'completed': json2.Any(completed)
		'failed':    candidates.len - completed - deferred - cancelled
		'selected':  candidates.len
	}
	if deferred > 0 { totals['deferred'] = deferred }
	if cancelled > 0 { totals['cancelled'] = cancelled }
	return totals
}

fn vroom_worker(root string, policy string, continuous bool) !json2.Any {
	source := map_source(root, harness_host(policy))!
	mut seconds := 2
	for {
		report := drain_turns(source)!
		if !continuous { return report }
		if field(report.as_map(), 'selected').int() > 0 {
			seconds = 2
		} else {
			seconds = int_min(30, seconds * 2)
		}
		time.sleep(seconds * time.second)
	}
	return error('Vroom worker stopped')
}
