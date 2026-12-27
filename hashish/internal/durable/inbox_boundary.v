module durable

// Ordered placement from Pi Durable's inbox.ts. All output is provisional
// until a host commits the entire plan and replaces the same queue revision.
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

pub struct InboxBoundary {
pub:
	at             string
	steering_mode  string = 'one-at-a-time'
	follow_up_mode string = 'one-at-a-time'
	head           i64
	now            i64
	// Increasing, caller-supplied entry IDs for this transaction. Gaps
	// are allowed, stale writes consume none and unused IDs are ignored.
	entry_ids []i64
}

pub struct InboxPlan {
pub:
	remaining Inbox
	actions   []InboxAction
	entries   []json2.Any
	users     []i64
	first     i64
	head      i64
	reset     bool
}

fn (b InboxBoundary) validate_inbox_boundary() ! {
	if b.at !in ['postTools', 'final'] || b.steering_mode !in ['all', 'one-at-a-time']
		|| b.follow_up_mode !in ['all', 'one-at-a-time'] || b.now < 0 || b.now > compaction_safe
		|| b.head < 0 || b.head > compaction_safe || b.entry_ids.len > inbox_limit {
		return error('Invalid inbox boundary')
	}
	mut previous := b.head
	for id in b.entry_ids {
		if id <= previous || id > compaction_safe { return error('Invalid inbox entry allocation') }
		previous = id
	}
}

fn (row InboxItem) input_draft(now i64) map[string]json2.Any {
	mut entry := if 'entry' in row.value {
		tail_snapshot(field(row.value, 'entry')).as_map().clone()
	} else {
		{
			'kind': json2.Any('pi.user')
		}
	}
	entry['model'] = [json2.Any({
		'role':      json2.Any('user')
		'content':   tail_snapshot(field(row.value, 'content'))
		'timestamp': json2.Any(now)
	})]
	return entry
}

// Return a complete new queue, ordered effects and transcript records or
// fail with the original snapshot intact. A reset promotes postTools to
// final. Writes precede all selected inputs, even those queued earlier.
pub fn (q Inbox) apply_boundary(b InboxBoundary) !InboxPlan {
	if q.conversation_id == 0 { return error('Missing inbox scope') }
	b.validate_inbox_boundary()!
	reset := q.has_reset()
	is_final := b.at == 'final' || reset
	mut selected := []InboxItem{}
	mut inputs := []InboxItem{}
	mut remaining := []InboxItem{}
	mut steered := false
	mut followed := false
	for row in q.rows {
		if row.mode == 'write' {
			selected << row
		} else if row.mode == 'steer' && contracts.turn_select(true, is_final, steered, b.steering_mode == 'all') {
			inputs << row
			steered = true
		} else if row.mode == 'followUp' && contracts.turn_select(false, is_final, followed, b.follow_up_mode == 'all') {
			inputs << row
			followed = true
		} else {
			remaining << row
		}
	}
	mut actions := []InboxAction{}
	mut entries := []json2.Any{}
	mut users := []i64{}
	mut head := b.head
	mut first := i64(0)
	selected << inputs
	for row in selected {
		is_write := row.mode == 'write'
		mut draft := if is_write {
			tail_snapshot(field(row.value, 'entry')).as_map().clone()
		} else {
			row.input_draft(b.now)
		}
		if is_write && inbox_is_stale(head, draft)! {
			actions << InboxAction{row.id, 0, 'stale'}
			continue
		}
		id := b.entry_ids[entries.len] or { return error('Missing inbox entry allocation') }
		if 'head' in draft {
			if str_field(draft, 'head') == 'self' {
				head = id
				draft['head'] = id
			} else {
				head = inbox_id(field(draft, 'head'))!
				if head >= id { return error('Invalid inbox head target') }
			}
		}
		draft['id'] = id
		draft['conversationId'] = q.conversation_id
		entries << json2.Any(draft)
		actions << InboxAction{row.id, id, ''}
		if !is_write { users << row.id }
		if first == 0 { first = id }
	}
	return InboxPlan{
		remaining: Inbox{q.conversation_id, remaining}
		actions:   actions
		entries:   entries
		users:     users
		first:     first
		head:      head
		reset:     reset
	}
}
