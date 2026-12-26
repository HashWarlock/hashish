module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// Keep a sparse chain of empty replies alongside the text index. A new
// snapshot costs one pointer per receipt, regardless of intervening edits.
// Like message-N, the links are local to a room. A fork reads its parent's
// chain at the frozen source revision. A reset starts a fresh chain.
struct EmptyTurns {
	floor int
mut:
	head int
}

fn empty_turns(summary map[string]json2.Any, revision int) !EmptyTurns {
	reset := number(field(summary, 'resetRevision'))!
	if reset > revision { return error('Invalid Vroom empty turn reset') }
	if revision == 0 { return EmptyTurns{} }
	if 'emptyIndexAt' !in summary || number(field(summary, 'emptyIndexAt'))! != revision {
		// A legacy writer may have appended a receipt without a link.
		return EmptyTurns{floor: revision}
	}
	floor := if 'legacyThrough' in summary { number(field(summary, 'legacyThrough'))! } else { reset }
	head := if 'emptyHead' in summary { number(field(summary, 'emptyHead'))! } else { 0 }
	if floor < reset || floor > revision || (head != 0 && !contracts.completion_link(0, head, floor, revision)) {
		return error('Invalid Vroom empty turn index')
	}
	return EmptyTurns{floor, head}
}

fn stage_empty_turn(revision int, mut summary map[string]json2.Any, entry map[string]json2.Any,
	mut put map[string]json2.Any) ! {
	reset := number(field(summary, 'resetRevision'))!
	index := if str_field(entry, 'action') == 'reset' {
		EmptyTurns{floor: reset}
	} else {
		empty_turns(summary, revision)!
	}
	summary['emptyIndexAt'] = revision + 1
	if index.floor > reset { summary['legacyThrough'] = index.floor } else { summary.delete('legacyThrough') }
	if index.head == 0 { summary.delete('emptyHead') }
	if str_field(entry, 'action') == 'respond' && 'message' !in entry {
		put['prior-empty-' + (revision + 1).str()] = index.head
		summary['emptyHead'] = revision + 1
	}
}

// Read one gap between indexed text entries, newest first. At most 32
// already active generations can finish without a new prompt in the log.
// Older snapshots have no chain. Inspect only the gaps in the requested
// suffix, in bounded batches, without writing a migration on read.
fn (mut index EmptyTurns) after(root string, product string, snapshot chord.Snapshot, reset int,
	lower int, upper int) ![]json2.Any {
	mut rows := []json2.Any{}
	for index.head > lower {
		current := index.head
		key := 'prior-empty-' + current.str()
		links := chord.select_at(root, product, snapshot.id, snapshot.revision, ['entry-' + current.str(), key])!
		previous := number(field(links.docs, key))!
		if !contracts.completion_link(previous, current, index.floor, upper) {
			return error('Invalid Vroom empty turn link')
		}
		entry := committed_entry(links.docs, current)!
		if !model.empty_assistant(entry, reset, current) || rows.len >= 32 {
			return error('Invalid Vroom empty assistant reply')
		}
		rows << json2.Any(entry)
		index.head = previous
	}
	if index.head == lower { return error('Empty reply conflicts with text index') }
	mut end := if upper < index.floor { upper } else { index.floor }
	for end > lower {
		size := if end - lower > 32 { 32 } else { end - lower }
		mut keys := []string{cap: size}
		for offset in 0 .. size { keys << 'entry-' + (end - offset).str() }
		page := chord.select_at(root, product, snapshot.id, snapshot.revision, keys)!
		for offset in 0 .. size {
			revision := end - offset
			entry := committed_entry(page.docs, revision)!
			if model.empty_assistant(entry, reset, revision) {
				if rows.len >= 32 { return error('Too many Vroom empty replies') }
				rows << json2.Any(entry)
			}
		}
		end -= size
	}
	return rows
}
