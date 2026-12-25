module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.schema { catalog_blank }
import json2

// A committed response is the only text that can move a read position.
// Partial or interrupted output, user messages and tool receipts never do.
fn final_answer(entry map[string]json2.Any) bool {
	return str_field(entry, 'action') == 'respond' && str_field(entry, 'role') == 'assistant'
		&& !catalog_blank(str_field(entry, 'message'))
}

// Keep only public session facts in the shared summary. A terminal failure
// remains visible until the next task transition or a reset. Delay and
// retry checkpoints are still active work.
fn update_attention(mut summary map[string]json2.Any, entry map[string]json2.Any, revision int) {
	action := str_field(entry, 'action')
	if action == 'reset' {
		summary['answerRevision'] = 0
	}
	if final_answer(entry) {
		summary['answerRevision'] = revision
	}
	if action in ['generate', 'queue', 'hold', 'release', 'submit', 'claim', 'abort', 'complete', 'respond', 'reset', 'fail', 'resume'] {
		summary.delete('failureCode')
	}
	if action == 'fail' && str_field(entry, 'status') == 'failed' {
		code := str_field(entry, 'reason')
		summary['failureCode'] = if code in ['retry_limit', 'restart_limit', 'declined', 'interrupted', 'model_error', 'context_overflow', 'poll_limit', 'release_expired'] {
			code
		} else {
			'failed'
		}
	}
}

// Rooms predating the index get equivalent facts from their immutable
// snapshot. The next ordinary commit saves the index. Reading an old room
// must never publish a migration or advance its revision.
fn ensure_attention(root string, product string, mut summary map[string]json2.Any) ! {
	if 'answerRevision' in summary { return }
	rev := number(field(summary, 'revision'))!
	snapshot := chord.at(root, product, str_field(summary, 'id'), rev)!
	reset := number(field(summary, 'resetRevision'))!
	summary['answerRevision'] = 0
	if reset == 0 && 'sourceId' in summary {
		prefix := inherited(root, product, summary, 0)!
		if prefix.any(final_answer(it.as_map())) { summary['answerRevision'] = 1 }
	}
	for offset in reset .. rev {
		update_attention(mut summary, committed_entry(snapshot.docs, offset + 1)!, offset + 1)
	}
}

// A fork has a frozen inherited prefix at its first local revision. Parent
// revisions and private marks never become positions in the child.
pub fn session_facts(root string, product string, room map[string]json2.Any) !map[string]json2.Any {
	mut summary := room.clone()
	ensure_attention(root, product, mut summary)!
	answer := number(field(summary, 'answerRevision'))!
	if answer > number(field(summary, 'revision'))! || (answer > 0
		&& answer <= number(field(summary, 'resetRevision'))!) {
		return error('Inconsistent Vroom answer index')
	}
	mut facts := {
		'id':             field(summary, 'id')
		'product':        json2.Any(product)
		'answerRevision': json2.Any(answer)
		'activeTasks':    json2.Any(number(field(summary, 'activeTasks'))!)
	}
	if 'failureCode' in summary { facts['failureCode'] = field(summary, 'failureCode') }
	return facts
}

pub fn status_of(facts map[string]json2.Any, seen int) string {
	code := contracts.session_status('failureCode' in facts, field(facts, 'activeTasks').int(),
		seen, field(facts, 'answerRevision').int())
	return ['idle', 'unread', 'working', 'failed'][code]
}

// Re-resolve a proposed position from server-owned records. An out-of-date
// tab may acknowledge its displayed answer, never an arbitrary high cursor.
pub fn seen_answer(root string, product string, id string, answer int) !map[string]json2.Any {
	validate_scope(product)!
	validate_id(id)!
	if answer < 1 { return error('Invalid answer position') }
	snapshot := chord.select_docs(root, product, id, ['summary', 'entry-' + answer.str()])!
	room := checked_summary(snapshot, product)!
	facts := session_facts(root, product, room)!
	reset := number(field(room, 'resetRevision'))!
	newest := number(field(facts, 'answerRevision'))!
	entry := committed_entry(snapshot.docs, answer)!
	mut final := final_answer(entry)
	if answer == 1 && reset == 0 && str_field(entry, 'action') == 'fork' {
		prefix := inherited(root, product, room, 0)!
		final = prefix.any(final_answer(it.as_map()))
	}
	if !contracts.read_mark_allowed(answer, reset, newest, final) {
		return error('Expected an active committed answer')
	}
	return facts
}
