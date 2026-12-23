module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field }
import json2

// This entry point requires an authorization recheck after review, before
// the compare-and-swap. Generic apply cannot commit a compaction.
pub fn compact(root string, product string, actor string, args map[string]json2.Any, guard fn () !) !json2.Any {
	return write_attempt(root, product, actor, args, 'compact', 0, guard)!
}

// A fork copies the selected marker at the frozen source revision. Do not
// follow a mutable parent link or silently re-introduce the original text
// when a marker has been lost or damaged.
fn saved_summary(snapshot chord.Snapshot, summary map[string]json2.Any) !map[string]json2.Any {
	if 'compactedThrough' !in summary && 'summaryDigest' !in summary && 'context-summary' !in snapshot.docs {
		return map[string]json2.Any{}
	}
	raw := field(snapshot.docs, 'context-summary')
	if raw !is map[string]json2.Any || raw.as_map().len != 5
		|| digest(raw) != str_field(summary, 'summaryDigest') {
		return error('Invalid Vroom context summary')
	}
	note := raw.as_map()
	id := str_field(note, 'sourceId')
	validate_id(id)!
	at := number(field(note, 'revision'))!
	through := number(field(note, 'through'))!
	total := number(field(summary, 'messageCount'))!
	if at <= 0 || (id == snapshot.id && (at > snapshot.revision || at <= number(field(summary, 'resetRevision'))!))
		|| (id != snapshot.id && ('sourceId' !in summary || number(field(summary, 'resetRevision'))! != 0))
		|| through < 1 || through >= total || through != number(field(summary, 'compactedThrough'))!
		|| str_field(note, 'trust') != 'untrusted' || !text_ok(str_field(note, 'message'), 1024, true) {
		return error('Inconsistent Vroom context summary')
	}
	return note
}

fn store_summary(root string, product string, snapshot chord.Snapshot, args map[string]json2.Any,
	mut summary map[string]json2.Any, mut entry map[string]json2.Any, mut put map[string]json2.Any) ! {
	keep := number(field(args, 'keepRecentTokens'))!
	plan := summary_plan(root, product, snapshot.id, snapshot.revision, keep)!.as_map()
	previous := number(field(plan, 'previousThrough'))!
	through := number(field(plan, 'through'))!
	total := number(field(summary, 'messageCount'))!
	if !contracts.durable_summary_cut(previous, through, total, str_field(args, 'hash') == str_field(plan, 'hash')) {
		return error('No eligible Vroom summary or the reviewed plan changed')
	}
	note := {
		'message':  field(args, 'message')
		'through':  json2.Any(through)
		'revision': json2.Any(snapshot.revision + 1)
		'sourceId': json2.Any(snapshot.id)
		'trust':    json2.Any('untrusted')
	}
	entry['through'] = through
	summary['compactedThrough'] = through
	summary['summaryDigest'] = digest(note)
	put['context-summary'] = note
}
