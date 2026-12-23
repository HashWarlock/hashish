module durable

// Pi packages/durable/src/harness/inbox.ts (MIT, docs/vroom/PI-LICENSE).
// One already-authorized conversation at a fixed storage revision. This
// projection cannot admit submissions or grant authority to run anything.
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import json2

const inbox_limit = 4096

struct InboxItem {
	id    i64
	mode  string
	value map[string]json2.Any
}

// Inbox keeps an owned snapshot. Branches may share immutable items.
// Obtain a detached JSON copy with items() before leaving a transaction.
pub struct Inbox {
	conversation_id i64
	rows            []InboxItem
}

fn inbox_id(value json2.Any) !i64 {
	id, problem := schema_integer(value)
	if problem != 0 || id < 1 || id > compaction_safe { return error('Invalid inbox ID') }
	return id
}

// An empty model or edits list still affects placement. Only the absence
// of all three fields marks a display-only draft.
pub fn inbox_is_display_only(draft map[string]json2.Any) bool {
	return 'model' !in draft && 'head' !in draft && 'edits' !in draft
}

pub fn inbox_is_stale(head i64, draft map[string]json2.Any) !bool {
	if head < 0 || head > compaction_safe { return error('Invalid inbox head') }
	if 'head' !in draft || str_field(draft, 'head') == 'self' { return false }
	return inbox_id(field(draft, 'head'))! < head
}

// Project an untyped custom user entry before enqueueing it. Callers
// cannot replace the model, reset the head or inject transcript edits.
pub fn inbox_pick_input_entry(entry map[string]json2.Any) !map[string]json2.Any {
	kind := str_field(entry, 'kind')
	if kind == '' { return error('Missing inbox input kind') }
	mut picked := {
		'kind': json2.Any(kind)
	}
	if 'data' in entry { picked['data'] = field(entry, 'data') }
	mut budget := CompactionBudget{}
	budget.compaction_accept(picked, 0) or { return error('Invalid or oversized inbox input') }
	return tail_snapshot(picked).as_map()
}

fn inbox_validate_entry(raw json2.Any, is_write bool) ! {
	if raw !is map[string]json2.Any || str_field(raw.as_map(), 'kind') == '' {
		return error('Invalid inbox entry')
	}
	entry := raw.as_map()
	for key, value in entry {
		if key in ['kind', 'data'] { continue }
		if !is_write { return error('Unexpected inbox input field') }
		match key {
			'model', 'edits' {
				if value !is []json2.Any { return error('Invalid inbox entry list') }
			}
			'head' {
				if str_field(entry, 'head') != 'self' { inbox_id(value)! }
			}
			else { return error('Unexpected inbox write field') }
		}
	}
}

fn inbox_item(raw json2.Any) !InboxItem {
	if raw !is map[string]json2.Any { return error('Invalid inbox item') }
	id := inbox_id(field(raw, 'id'))!
	mode := str_field(raw, 'mode')
	match mode {
		'write' {
			if raw.len != 3 { return error('Unexpected inbox write property') }
			inbox_validate_entry(field(raw, 'entry'), true)!
		}
		'steer', 'followUp' {
			content := field(raw, 'content')
			if content !is string && content !is []json2.Any {
				return error('Invalid inbox content')
			}
			for key, _ in raw {
				if key !in ['id', 'mode', 'content', 'entry', 'onAbort'] {
					return error('Unexpected inbox input property')
				}
			}
			if 'onAbort' in raw && str_field(raw, 'onAbort') != 'keep' {
				return error('Unexpected inbox abort policy')
			}
			if 'entry' in raw { inbox_validate_entry(field(raw, 'entry'), false)! }
		}
		else { return error('Unknown inbox mode') }
	}
	return InboxItem{id, mode, tail_snapshot(raw).as_map()}
}

// Validate ordering and the queue envelope, then copy the authorized
// JSON. The host remains responsible for entry semantics and visibility.
pub fn inbox_snapshot(conversation_id i64, items []json2.Any) !Inbox {
	if conversation_id < 1 || conversation_id > compaction_safe || items.len > inbox_limit {
		return error('Invalid inbox scope or size')
	}
	mut rows := []InboxItem{cap: items.len}
	mut previous := i64(0)
	mut budget := CompactionBudget{}
	for raw in items {
		budget.compaction_accept(raw, 0) or { return error('Invalid or oversized inbox JSON') }
		row := inbox_item(raw)!
		if row.id <= previous { return error('Unordered inbox submission IDs') }
		rows << row
		previous = row.id
	}
	return Inbox{conversation_id, rows}
}

pub fn (q Inbox) items() []json2.Any {
	return q.rows.map(tail_snapshot(it.value))
}

pub fn (q Inbox) checkpoint() bool {
	return q.rows.len == 0
}

pub fn (q Inbox) has_reset() bool {
	for row in q.rows {
		if row.mode == 'write' && str_field(field(row.value, 'entry').as_map(), 'head') == 'self' {
			return true
		}
	}
	return false
}

// Removing a withdrawn submission leaves settlement to the caller.
pub fn (q Inbox) remove(submission_id i64) !Inbox {
	if q.conversation_id == 0 || submission_id < 1 || submission_id > compaction_safe {
		return error('Invalid inbox removal')
	}
	return Inbox{q.conversation_id, q.rows.filter(it.id != submission_id)}
}

// A nonzero entry_id requests placement. Otherwise settle the submission
// as unanswered with reason. Preserve this order when committing.
pub struct InboxAction {
pub:
	submission_id i64
	entry_id      i64
	reason        string
}

pub struct InboxWithdrawal {
pub:
	remaining Inbox
	actions   []InboxAction
	withdrawn []json2.Any
}

pub fn (q Inbox) withdraw_aborted_inputs() !InboxWithdrawal {
	return q.withdraw(true, 'aborted')
}

pub fn (q Inbox) withdraw_queued_inputs(reason string) !InboxWithdrawal {
	return q.withdraw(false, reason)
}

fn (q Inbox) withdraw(abort bool, reason string) !InboxWithdrawal {
	if q.conversation_id == 0 { return error('Missing inbox scope') }
	compaction_string(reason, compaction_budget) or { return error('Invalid inbox reason') }
	mut remaining := []InboxItem{}
	mut actions := []InboxAction{}
	mut withdrawn := []json2.Any{}
	for row in q.rows {
		if row.mode == 'write' || (abort && str_field(row.value, 'onAbort') == 'keep') {
			remaining << row
			continue
		}
		mut item := tail_snapshot(row.value).as_map().clone()
		item['conversationId'] = q.conversation_id
		withdrawn << json2.Any(item)
		actions << InboxAction{row.id, 0, reason}
	}
	// Pi settles while removing in reverse, then delivers in queue order.
	return InboxWithdrawal{Inbox{q.conversation_id, remaining}, actions.reverse(), withdrawn}
}
