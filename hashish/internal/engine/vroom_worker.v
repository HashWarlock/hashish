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
	providers := if 'vroom.generate' in skills {
		h.model_providers(host.actor).map(str_field(it.as_map(), 'name'))
	} else {
		[]string{}
	}
	mut ready := []json2.Any{}
	candidates := if room == '' {
		durable.pending_for(h.root, product, actor, 8, providers)!
	} else {
		durable.pending_in_room(h.root, product, actor, room, 8, providers)!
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
fn run_candidate(source MapSource, item json2.Any) bool {
	room := source.host.call(source.root, Operation{
		action: 'vroom.cli'
		request: {
			'product': json2.Any(source.product)
			'tool': json2.Any('vroom.run')
			'args': item
		}
	}) or { return false }
	task_id := str_field(item.as_map(), 'taskId')
	tasks := field(room.as_map(), 'tasks').as_array()
	return tasks.any(str_field(it.as_map(), 'id') == task_id && str_field(it.as_map(), 'status') == 'completed')
}

fn drain_turns(source MapSource) !json2.Any {
	candidates := scan_turns(source, '')!
	mut completed := 0
	for item in candidates {
		if run_candidate(source, item) { completed++ }
	}
	failed := candidates.len - completed
	return {
		'completed': json2.Any(completed)
		'failed':    failed
		'selected':  candidates.len
	}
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
