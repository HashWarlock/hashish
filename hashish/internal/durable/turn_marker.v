module durable

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// The summary is the first visible context entry. Keep all newer
// contributions, including entries added while the provider was running.
fn (mut d TurnDraft) install_marker(marker json2.Any) ! {
	q := d.state.summary
	kept := q.plan.first_kept
	rows := d.state.entries.filter('head' !in it.as_map() && field(it.as_map(),'id').i64() >= kept)
	if rows.len == 0 || query_id(rows[0].as_map(),'id')! != kept
		|| query_id(marker.as_map(),'head')! != kept { return error(turn_invalid) }
	id := d.allocate()
	if query_id(marker.as_map(),'id')! != id { return error(turn_invalid) }
	d.state.head = contracts.turn_summary_head(d.state.head,kept,true)
	d.state.entries = [marker]
	// Each retained entry contributes a flat list of model messages.
	// A whole slice can itself be boxed as a single json2.Any.
	for row in rows { d.state.entries << row }
	d.state.messages = []
	for row in d.state.entries {
		for message in field(row.as_map(),'model').as_array() { d.state.messages << message }
	}
	d.emit('entry',marker)
	d.summary_done('placed',id)
}

fn (mut d TurnDraft) admit_marker(host TurnHost, text string) ! {
	if !text_ok(text,2048,true) { return error(turn_invalid) }
	q := d.state.summary
	route := contracts.turn_summary_place(q.owner != 0,d.state.run != 0,false,d.state.head,
		q.plan.first_kept,q.plan.tail)
	if route == 0 { return error(turn_invalid) }
	mut entry := {
		'kind': json2.Any('pi.compaction')
		'head': q.plan.first_kept
		'data': {'reason':json2.Any(q.reason)}
		'model': [json2.Any({'role':json2.Any('user'),'timestamp':d.state.seq,
			'content':[turn_block(summary_prefix_text + text + summary_suffix_text)]})]
	}
	if q.owner != 0 {
		if q.owner != d.state.run || route != 3 { return error(turn_invalid) }
		entry['id'] = d.state.next
		entry['conversationId'] = 1
		d.install_marker(entry)!
		return
	}
	// Writes precede selected inputs and do not use an input quota. A
	// separate write queue lets the last of eight user slots stay usable.
	id := d.allocate()
	box := inbox_snapshot(1,[])!
	admitted := box.admit_submission({
		'type':json2.Any('write')
		'requestId':'compaction:' + q.id.str()
		'entry':entry
	},InboxAdmissionState{next_id:id,busy:d.state.run != 0,boundary:d.boundary(host,'final',d.state.next,1)})!
	d.emit('submission',admitted.created)
	d.state.summary = TurnSummary{...q,submission:id}
	if route == 2 && admitted.status == 'queued' {
		d.state.summary = TurnSummary{...q,phase:'queued',submission:id,pending:admitted.plan.remaining,
			source:[],ticket:'',due:0}
	} else if route == 1 && str_field(admitted.created,'reason') == 'stale' {
		d.summary_done('stale',0)
	} else if route == 3 && admitted.status == 'done' && admitted.plan.entries.len == 1 {
		d.install_marker(admitted.plan.entries[0])!
	} else { return error(turn_invalid) }
}

fn (mut d TurnDraft) flush_summary(host TurnHost) ! {
	q := d.state.summary
	if q.phase != 'queued' { return }
	route := contracts.turn_summary_place(false,d.state.run != 0,true,d.state.head,
		q.plan.first_kept,q.plan.tail)
	plan := q.pending.apply_boundary(d.boundary(host,'final',d.state.next,1))!
	if plan.actions.len != 1 || plan.actions[0].submission_id != q.submission { return error(turn_invalid) }
	mut row := {
		'id':json2.Any(q.submission)
		'conversationId':1
		'type':'write'
		'requestId':'compaction:' + q.id.str()
	}
	if route == 1 && plan.actions[0].reason == 'stale' && plan.entries.len == 0 {
		row['status'] = 'unanswered'
		row['reason'] = 'stale'
		d.summary_done('stale',0)
	} else if route == 3 && plan.entries.len == 1 {
		row['status'] = 'done'
		row['entry'] = d.state.next
		d.install_marker(plan.entries[0])!
	} else { return error(turn_invalid) }
	d.emit('submission',row)
}
