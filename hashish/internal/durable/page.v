module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// The room revision fixes the active ordinals for the entire page. A
// subsequent call can use that same revision even after a reset or fork.
pub fn transcript_page(root string, product string, id string, query map[string]json2.Any) !json2.Any {
	validate_scope(product)!
	validate_id(id)!
	mut limit := 0
	mut minimum := 1
	mut maximum := 2147483647
	mut at := 0
	mut ascending := false
	for key, value in query {
		if key == 'order' {
			if value !is string || value !in ['ascending', 'descending'] {
				return error('Invalid Vroom entry order')
			}
			ascending = value == 'ascending'
			continue
		}
		n := number(value)!
		if n < 1 { return error('Expected a positive Vroom entry parameter') }
		match key {
			'limit' { limit = n }
			'minEntry' { minimum = n }
			'maxEntry' { maximum = n }
			'atRevision' { at = n }
			else { return error('Unknown Vroom entry parameter') }
		}
	}
	if limit < 1 || limit > 100 { return error('Expected a Vroom entry limit of 1 to 100') }
	snapshot := if at > 0 {
		chord.select_at(root, product, id, at, ['summary'])!
	} else {
		chord.select_docs(root, product, id, ['summary'])!
	}
	summary := checked_summary(snapshot, product)!
	total := number(field(summary, 'messageCount'))!
	first, last, more := contracts.transcript_range(total, minimum, maximum, limit, ascending)
	mut items := []json2.Any{cap: limit}
	if first > 0 {
		collect_entries(root, product, summary, first, last, 0, mut items)!
	}
	return {
		'id':       json2.Any(id)
		'product':  json2.Any(product)
		'revision': json2.Any(snapshot.revision)
		'total':    json2.Any(total)
		'items':    json2.Any(items)
		'more':     json2.Any(more)
	}
}

// A fork inherits an exact prefix. Split the bounded interval once per
// source and read its frozen ordinals before the child's own messages.
// A reset starts new ordinals and severs the inherited prefix.
fn collect_entries(root string, product string, summary map[string]json2.Any, first int, last int,
	depth int, mut items []json2.Any) ! {
	id := str_field(summary, 'id')
	point := number(field(summary, 'revision'))!
	reset := number(field(summary, 'resetRevision'))!
	total := number(field(summary, 'messageCount'))!
	mut inherited_count := 0
	if reset == 0 && 'sourceId' in summary {
		if depth >= 16 { return error('Vroom fork depth exceeded') }
		source := str_field(summary, 'sourceId')
		validate_id(source)!
		cutoff := number(field(summary, 'sourceRevision'))!
		parent := checked_summary(chord.select_at(root, product, source, cutoff, ['summary'])!,
			product)!
		inherited_count = number(field(parent, 'messageCount'))!
		if inherited_count > total { return error('Inconsistent Vroom fork message count') }
		if first <= inherited_count {
			collect_entries(root, product, parent, first, int_min(last, inherited_count), depth + 1,
				mut items)!
		}
	}
	continuation := 'hasResetMessage' in summary
	if reset > point || total - inherited_count > point - reset + int(continuation) {
		return error('Inconsistent Vroom message count')
	}
	if last <= inherited_count { return }
	start := if first > inherited_count { first } else { inherited_count + 1 }
	mut names := []string{}
	for offset in 0 .. last - start + 1 {
		names << 'message-' + (start + offset).str()
	}
	index := chord.select_at(root, product, id, point, names)!
	mut revisions := []int{}
	mut previous := 0
	for offset, name in names {
		revision := number(field(index.docs, name))!
		if revision <= previous || revision > point
			|| !contracts.vroom_message_index(start + offset, revision, reset, continuation) {
			return error('Invalid Vroom message index')
		}
		revisions << revision
		previous = revision
	}
	records := chord.select_at(root, product, id, point, revisions.map('entry-' + it.str()))!
	for offset, revision in revisions {
		entry := committed_entry(records.docs, revision)!
		action := str_field(entry, 'action')
		message := str_field(entry, 'message')
		if !contracts.vroom_message(action, message != '', false, reset, revision) || !text_ok(message, 4096, true) {
			return error('Unexpected Vroom message index target')
		}
		// Project a closed shape. Never include actor, provider or task data.
		items << json2.Any({
			'id':       json2.Any(start + offset)
			'sourceId': json2.Any(id)
			'revision': json2.Any(revision)
			'role':     json2.Any(if action == 'respond' { 'assistant' } else { 'user' })
			'message':  json2.Any(message)
		})
	}
}
