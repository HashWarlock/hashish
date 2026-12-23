module durable

// Plan Pi Durable's admitSubmission (harness/submissions.ts) from a
// consistent, authorized snapshot. No host writes, wakeups or trace links.
import hashish.internal.model { field, str_field }
import json2

// Supply a prior record only for a successful conversation/request lookup.
// The host must ensure it is visible to the caller at the pinned revision.
pub struct InboxPrior {
pub:
	conversation_id i64
	request_id      string
	id              i64
	kind            string
	status          string
}

pub struct InboxAdmissionState {
pub:
	next_id      i64
	busy         bool
	failed_first i64
	prior        ?InboxPrior
	boundary     InboxBoundary
}

// created is the initial submission record, empty on replay. A queued
// record may be placed by plan.actions in this same transaction. A run
// should start only when run_inputs is nonempty.
pub struct InboxAdmission {
pub:
	id         i64
	status     string
	created    map[string]json2.Any
	plan       InboxPlan
	run_inputs []i64
	run_first  i64
}

fn inbox_validate_submission(draft map[string]json2.Any) ! {
	mut budget := CompactionBudget{}
	budget.compaction_accept(draft, 0) or { return error('Invalid or oversized submission') }
	kind := str_field(draft, 'type')
	if kind !in ['input', 'write', 'continue'] { return error('Invalid submission type') }
	for key, _ in draft {
		if key in ['type', 'requestId', 'notify'] { continue }
		if kind == 'write' && key == 'entry' { continue }
		if kind == 'input' && key in ['content', 'entry', 'whenIdle', 'whenBusy', 'onAbort'] {
			continue
		}
		return error('Unexpected submission field')
	}
	if 'requestId' in draft {
		request := str_field(draft, 'requestId')
		if request == '' || request.contains('\x00') { return error('Invalid inbox request ID') }
	}
	if 'notify' in draft {
		notify := field(draft, 'notify')
		if notify !is map[string]json2.Any || notify.as_map().len != 2
			|| field(notify.as_map(), 'key') !is string {
			return error('Invalid inbox notification')
		}
		inbox_id(field(notify.as_map(), 'taskId'))!
	}
	if kind == 'input' {
		content := field(draft, 'content')
		if content !is string && content !is []json2.Any { return error('Invalid inbox content') }
		if 'entry' in draft {
			entry := field(draft, 'entry')
			if entry !is map[string]json2.Any || str_field(entry.as_map(), 'kind') == '' {
				return error('Missing inbox input kind')
			}
		}
		if ('whenBusy' in draft && str_field(draft, 'whenBusy') !in ['steer', 'followUp', 'reject'])
			|| ('whenIdle' in draft && str_field(draft, 'whenIdle') != 'reject')
			|| ('onAbort' in draft && str_field(draft, 'onAbort') !in ['keep', 'withdraw']) {
			return error('Invalid inbox submission policy')
		}
	} else if kind == 'write' {
		inbox_validate_entry(field(draft, 'entry'), true)!
	}
}

fn inbox_submission_item(id i64, draft map[string]json2.Any) !json2.Any {
	if str_field(draft, 'type') == 'write' {
		return {
			'id':    json2.Any(id)
			'mode':  json2.Any('write')
			'entry': field(draft, 'entry')
		}
	}
	mut item := {
		'id':      json2.Any(id)
		'mode':    json2.Any(if str_field(draft, 'whenBusy') == 'steer' {
			'steer'
		} else {
			'followUp'
		})
		'content': field(draft, 'content')
	}
	if 'entry' in draft {
		item['entry'] = inbox_pick_input_entry(field(draft, 'entry').as_map())!
	}
	if str_field(draft, 'onAbort') == 'keep' { item['onAbort'] = 'keep' }
	return item
}

fn (q Inbox) previous_admission(prior InboxPrior, draft map[string]json2.Any, head i64) !InboxAdmission {
	if prior.conversation_id != q.conversation_id || prior.request_id == ''
		|| prior.request_id != str_field(draft, 'requestId') || prior.id < 1 || prior.id > compaction_safe
		|| prior.status !in ['placed', 'queued', 'done', 'unanswered'] {
		return error('Invalid inbox prior request')
	}
	if prior.kind != str_field(draft, 'type') { return error('Submission type conflict') }
	return InboxAdmission{
		id:     prior.id
		status: if prior.status == 'unanswered' { 'done' } else { prior.status }
		plan:   InboxPlan{ remaining: q, head: head }
	}
}

// Use a final boundary for admission. Busy queues defer placement until a
// later boundary. A display-only write can bypass a queue unless a reset
// is waiting to change the active context.
pub fn (q Inbox) admit_submission(draft map[string]json2.Any, state InboxAdmissionState) !InboxAdmission {
	b := state.boundary
	if q.conversation_id == 0 || b.at != 'final' || state.failed_first < 0
		|| state.failed_first > compaction_safe {
		return error('Invalid inbox admission state')
	}
	b.validate_inbox_boundary()!
	inbox_validate_submission(draft)!
	if prior := state.prior { return q.previous_admission(prior, draft, b.head)! }
	kind := str_field(draft, 'type')
	if state.busy && (kind == 'continue' || str_field(draft, 'whenBusy') == 'reject') {
		return error('ConversationBusy')
	}
	if !state.busy && str_field(draft, 'whenIdle') == 'reject' { return error('ConversationIdle') }
	id := state.next_id
	if id < 1 || id > compaction_safe || (q.rows.len > 0 && id <= q.rows.last().id) {
		return error('Invalid next submission ID')
	}
	mut record := {
		'id':             json2.Any(id)
		'conversationId': json2.Any(q.conversation_id)
		'type':           json2.Any(kind)
	}
	for key in ['requestId', 'notify'] {
		if key in draft { record[key] = tail_snapshot(field(draft, key)) }
	}
	if kind == 'continue' {
		plan := q.apply_boundary(b)!
		record['status'] = 'placed'
		mut inputs := plan.users.clone()
		inputs << id
		return InboxAdmission{
			id:         id
			status:     'placed'
			created:    record
			plan:       plan
			run_inputs: inputs
			run_first:  if state.failed_first != 0 { state.failed_first } else { plan.first }
		}
	}
	item := inbox_submission_item(id, draft)!
	display := kind == 'write' && inbox_is_display_only(field(draft, 'entry').as_map()) && !q.has_reset()
	if display || (!state.busy && q.checkpoint()) {
		// A direct placement creates the record in its resolved state.
		// Do not emit a second placement action for this new record.
		placed := inbox_snapshot(q.conversation_id, [item])!.apply_boundary(b)!
		status := if kind == 'write' { 'done' } else { 'placed' }
		if placed.first == 0 {
			record['status'] = 'unanswered'
			record['reason'] = 'stale'
		} else {
			record['status'] = status
			record['entry'] = placed.first
		}
		return InboxAdmission{
			id:         id
			status:     status
			created:    record
			plan:       InboxPlan{ ...placed, remaining: q, actions: []InboxAction{} }
			run_inputs: placed.users.clone()
			run_first:  if kind == 'input' { placed.first } else { 0 }
		}
	}
	mut items := q.items()
	items << item
	queued_box := inbox_snapshot(q.conversation_id, items)!
	record['status'] = 'queued'
	if state.busy {
		return InboxAdmission{
			id:      id
			status:  'queued'
			created: record
			plan:    InboxPlan{ remaining: queued_box, head: b.head }
		}
	}
	plan := queued_box.apply_boundary(b)!
	status := if kind == 'write' {
		'done'
	} else if plan.users.len > 0 && plan.users.last() == id {
		'placed'
	} else {
		'queued'
	}
	return InboxAdmission{
		id:         id
		status:     status
		created:    record
		plan:       plan
		run_inputs: plan.users.clone()
		run_first:  if plan.users.len > 0 { plan.first } else { 0 }
	}
}
