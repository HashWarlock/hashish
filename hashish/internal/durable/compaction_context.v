module durable

// The caller supplies the visible entries in order, with edits already
// applied. Omitted entries have no messages. A previous summary, when
// present, is the first entry and can have an ID newer than retained rows.
import hashish.internal.model { field, str_field }
import json2

pub struct CompactionEntry {
pub:
	id       i64
	messages []json2.Any
	baseline bool
}

struct CompactionRow {
	id     i64
	end    int
	tokens i64
mut:
	candidate bool
}

pub struct CompactionView {
	rows     []CompactionRow
	messages []CompactionMessage
	marker   i64
	baseline i64
}

// A steering message between an assistant and a later result of its calls
// must not start a retained range. Track pending candidate rows until a
// matching result invalidates them or another assistant closes the group.
pub fn compaction_view(entries []CompactionEntry, head bool) !CompactionView {
	if entries.len > compaction_limit || (head && entries.len == 0) {
		return error('Invalid compaction entry count')
	}
	marker := if head { entries[0].id } else { i64(0) }
	mut previous := i64(0)
	mut baseline := i64(0)
	mut budget := CompactionBudget{}
	mut rows := []CompactionRow{cap: entries.len}
	mut messages := []CompactionMessage{}
	mut calls := map[string]bool{}
	mut steering := []int{}
	mut count := 0
	for i, entry in entries {
		if entry.id <= previous || entry.id > compaction_safe || (i > 0 && entry.id == marker) {
			return error('Invalid compaction entry order')
		}
		if !head || i > 0 { previous = entry.id }
		if entry.messages.len > compaction_limit - count {
			return error('Compaction message limit exceeded')
		}
		count += entry.messages.len
		if entry.baseline {
			if baseline != 0 || entry.id <= marker { return error('Invalid compaction baseline') }
			baseline = entry.id
		}
		mut candidate := false
		mut tokens := i64(0)
		start := messages.len
		for raw in entry.messages {
			budget.compaction_accept(raw, 0)!
			if raw is map[string]json2.Any && str_field(raw, 'role') == 'assistant'
				&& str_field(raw, 'stopReason') in ['aborted', 'error', 'deferred'] {
				continue
			}
			message := compaction_message(tail_snapshot(raw), entry.id)!
			if start == messages.len && entry.id != marker {
				candidate = message.role in ['user', 'assistant']
				if message.role == 'user' && calls.len > 0 { steering << i }
			}
			if message.role == 'assistant' {
				calls = map[string]bool{}
				steering.clear()
				for call in message.calls { calls[call.id] = true }
			} else if message.role == 'toolResult' && message.result_id in calls {
				for idx in steering {
					if idx == i { candidate = false } else { rows[idx].candidate = false }
				}
				steering.clear()
			}
			tokens += message.tokens
			messages << message
		}
		rows << CompactionRow{entry.id, messages.len, tokens, candidate}
	}
	return CompactionView{rows, messages, marker, baseline}
}

// Return the zero-based first retained entry. Budget walks count unordered
// contributions. Tool results are re-ordered only for model requests.
pub fn compaction_select_cut(view CompactionView, keep_recent_tokens i64) ?int {
	if keep_recent_tokens < 0 || keep_recent_tokens > compaction_safe { return none }
	start := if view.marker == 0 { 0 } else { 1 }
	mut last := -1
	for i in start .. view.rows.len {
		if view.rows[i].candidate { last = i }
	}
	if last < 0 { return none }
	mut cut := last
	mut kept := i64(0)
	for i := view.rows.len - 1; i >= start; i-- {
		row := view.rows[i]
		if row.candidate { cut = i }
		kept += row.tokens
		if kept < keep_recent_tokens { continue }
		skip := if start == 1 { view.rows[0].end } else { 0 }
		if cut <= start || view.rows[cut - 1].end <= skip { return none }
		return cut
	}
	return none
}

fn compaction_missing(call CompactionCall, assistant CompactionMessage) !CompactionMessage {
	text := 'Tool result unavailable: history ends before this call completed.'
	raw := json2.Any({
		'role':       json2.Any('toolResult')
		'toolCallId': call.id
		'toolName':   call.name
		'content':    [json2.Any({
			'type': json2.Any('text')
			'text': text
		})]
		'isError':    true
		'details':    {
			'reason': json2.Any('missing_result')
		}
		'timestamp':  field(assistant.raw.as_map(), 'timestamp')
	})
	return compaction_message(raw, assistant.entry_id)!
}

// Pi orderToolResults uses the first result before the next assistant,
// preserves call order and inserts an error result for each missing call.
fn compaction_order(messages []CompactionMessage) ![]CompactionMessage {
	mut ordered := []CompactionMessage{}
	for i, message in messages {
		if message.role == 'toolResult' { continue }
		if ordered.len == compaction_limit { return error('Ordered compaction context too large') }
		ordered << message
		if message.calls.len == 0 { continue }
		if message.calls.len > compaction_limit - ordered.len {
			return error('Ordered compaction context too large')
		}
		mut results := map[string]int{}
		for j := i + 1; j < messages.len; j++ {
			next := messages[j]
			if next.role == 'assistant' { break }
			if next.role == 'toolResult' && next.result_id !in results {
				results[next.result_id] = j
			}
		}
		for call in message.calls {
			if idx := results[call.id] {
				ordered << messages[idx]
			} else {
				ordered << compaction_missing(call, message)!
			}
		}
	}
	return ordered
}

pub fn compaction_summarized_messages(view CompactionView, cut int) ![]json2.Any {
	if cut < 0 || cut > view.rows.len { return error('Invalid compaction cut') }
	if cut == 0 { return []json2.Any{} }
	ordered := compaction_order(view.messages[..view.rows[cut - 1].end])!
	mut copies := []json2.Any{cap: ordered.len}
	mut budget := CompactionBudget{}
	for message in ordered {
		budget.compaction_accept(message.raw, 0)!
		copies << tail_snapshot(message.raw)
	}
	return copies
}

// The newest measured assistant after the marker replaces all earlier
// estimates. Even a retained assistant with a larger usage cannot replace
// the marker if its record ID predates it.
pub fn compaction_estimate_context(view CompactionView, extra []json2.Any) !i64 {
	if extra.len > compaction_limit { return error('Too many planned compaction messages') }
	ordered := compaction_order(view.messages)!
	mut tokens := i64(0)
	mut seen_system := false
	mut measured := false
	for message in ordered {
		if message.role == 'assistant' && message.entry_id > view.marker && message.usage > 0 {
			tokens = message.usage
			measured = true
			continue
		}
		if message.role == 'system' && !seen_system {
			seen_system = true
			// leadWithSystem moved the baseline before the measured answer.
			if measured && message.entry_id == view.baseline { continue }
		}
		tokens += message.tokens
	}
	mut budget := CompactionBudget{}
	for raw in extra {
		budget.compaction_accept(raw, 0)!
		tokens += compaction_message(raw, 0)!.tokens
	}
	if tokens > compaction_safe { return error('Compaction context usage exceeds the safe limit') }
	return tokens
}
