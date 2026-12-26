module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// Read recent active messages by ordinal, skipping unrelated commits.
// Each page is bound to one revision even when a concurrent writer resets
// the room. Only consult the frozen parent when we reach inherited history.
fn recent(root string, product string, snapshot chord.Snapshot, depth int, budget int, through int,
	mut messages []json2.Any) !int {
	summary := checked_summary(snapshot, product)!
	reset := number(field(summary, 'resetRevision'))!
	mut count := number(field(summary, 'messageCount'))!
	mut left := budget
	mut previous := snapshot.revision
	mut empty := empty_turns(summary, snapshot.revision)!
	for count > through && left > 64 {
		mut names := []string{}
		for i in 0 .. 32 {
			if i >= count - through || i * 65 >= left { break }
			names << 'message-' + (count - i).str()
		}
		index := chord.select_at(root, product, snapshot.id, snapshot.revision, names)!
		mut revisions := []int{}
		mut upper := previous
		for offset, name in names {
			if name !in index.docs { break }
			revision := number(field(index.docs, name))!
			if revision > previous
				|| !contracts.vroom_message_index(count - offset, revision, reset, 'hasResetMessage' in summary) {
				return error('Invalid Vroom message index')
			}
			previous = revision - 1
			revisions << revision
		}
		if revisions.len > 0 {
			// Check the oldest pointer on each page, even if the packet
			// budget stops this read before the compaction boundary.
			if through > 0 {
				check_retained_index(root, product, snapshot.id, count - revisions.len + 1,
					revisions.last())!
			}
			entries := chord.select_at(root, product, snapshot.id, snapshot.revision,
				revisions.map('entry-' + it.str()))!
			for revision in revisions {
				mut entry := committed_entry(entries.docs, revision)!.clone()
				if !contracts.vroom_message(str_field(entry, 'action'), 'message' in entry, false, reset, revision) {
					return error('Unexpected Vroom message index target')
				}
				for raw in empty.after(root, product, snapshot, reset, revision, upper)! {
					if left < 64 { return count }
					left -= 64
					mut turn := raw.as_map().clone()
					if depth > 0 {
						turn['inherited'] = true
						turn['sourceId'] = snapshot.id
					}
					messages << json2.Any(turn)
				}
				upper = revision - 1
				// The packet's timestamp, trust, revision and JSON framing add
				// at least 64 bytes. The builder accounts for exact encoding,
				// source IDs, evidence and the remaining envelope afterwards.
				left -= 64 + str_field(entry, 'message').len
				if left < 0 { return count }
				if depth > 0 {
					entry['inherited'] = true
					entry['sourceId'] = snapshot.id
				}
				messages << json2.Any(entry)
				count--
			}
		}
		if revisions.len < names.len && left > 64 {
			if empty.head != 0 || reset != 0 || depth >= 16 || 'sourceId' !in summary {
				return error('Missing Vroom message index')
			}
			source := str_field(summary, 'sourceId')
			validate_id(source)!
			parent := chord.select_at(root, product, source, number(field(summary, 'sourceRevision'))!,
				['summary'])!
			if number(field(checked_summary(parent, product)!, 'messageCount'))! != count {
				return error('Inconsistent Vroom fork message count')
			}
			return recent(root, product, parent, depth + 1, left, through, mut messages)!
		}
	}
	if count == 0 && empty.head != 0 { return error('Unanchored Vroom empty turn') }
	return count
}

// Build the bounded input to the context packet. This projection neither
// mutates the transcript nor turns an omitted prefix into trusted evidence.
pub fn read_context(root string, product string, id string, budget int) !json2.Any {
	if budget < 2048 || budget > 65536 { return error('Expected a budget of 2048 to 65536 bytes') }
	validate_scope(product)!
	validate_id(id)!
	snapshot := chord.select_docs(root, product, id, ['summary', 'pins', 'context-summary'])!
	return project_context(root, product, snapshot, budget)!
}

// Rebuild exactly the input transcript that preceded a submitted prompt.
// A caller must supply a committed revision. Never fall back to the head.
pub fn read_context_at(root string, product string, id string, revision int, budget int) !json2.Any {
	if revision <= 0 { return error('Expected a committed Vroom revision') }
	if budget < 2048 || budget > 65536 { return error('Expected a budget of 2048 to 65536 bytes') }
	validate_scope(product)!
	validate_id(id)!
	snapshot := chord.select_at(root, product, id, revision, ['summary', 'pins', 'context-summary'])!
	return project_context(root, product, snapshot, budget)!
}

fn project_context(root string, product string, snapshot chord.Snapshot, budget int) !json2.Any {
	projection := saved_summary(snapshot, checked_summary(snapshot, product)!)!
	return project_with_summary(root, product, snapshot, budget, projection)
}

// A staged summary changes the boundary, never the committed ordinal
// index. Read the retained suffix from the original immutable snapshot.
fn project_with_summary(root string, product string, snapshot chord.Snapshot, budget int,
	projection map[string]json2.Any) !json2.Any {
	mut result := public_summary(snapshot, product)!
	mut messages := []json2.Any{}
	if projection.len > 0 { result['contextSummary'] = projection }
	omitted := recent(root, product, snapshot, 0, budget, field(projection, 'through').int(), mut messages)!
	result['entries'] = messages.reverse()
	// Receipts have no text ordinal. Count omitted text messages only.
	result['omittedEntries'] = omitted
	result['pins'] = field(snapshot.docs, 'pins')
	return result
}
