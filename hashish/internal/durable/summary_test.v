module durable

import hashish.internal.chord
import hashish.internal.model { digest, encode, field, sha, str_field }
import json2
import os
import rand

const review_author = 'reviewer@' + sha('reviewer')

fn review_edit(root string, id string, revision int, action string, extra map[string]json2.Any) ! {
	mut args := extra.clone()
	args['id'] = id
	args['requestId'] = rand.uuid_v4()
	args['revision'] = revision
	args['action'] = action
	apply(root, 'shop', review_author, args)!
}

fn review_room(root string) !string {
	id := rand.uuid_v4()
	review_edit(root, id, 0, 'create', {
		'title': json2.Any('Review')
	})!
	for i in 1 .. 5 {
		review_edit(root, id, i, 'message', {
			'message': json2.Any('Boundary note ${i}')
		})!
	}
	return id
}

fn review_proposal(root string, id string, rev int) !map[string]json2.Any {
	plan := summary_plan(root, 'shop', id, rev, 1)!.as_map()
	return {
		'id':               json2.Any(id)
		'action':           'compact'
		'requestId':        rand.uuid_v4()
		'revision':         rev
		'keepRecentTokens': 1
		'hash':             field(plan, 'hash')
		'message':          'Reviewed handoff'
	}
}

fn refuse_summary() ! { return error('Permission withdrawn') }

fn test_summary_rechecks_access_guards_the_revision_and_replays_only_exact_writes() ! {
	root := os.join_path(os.temp_dir(), 'summary-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := review_room(root)!
	args := review_proposal(root, id, 5)!
	if _ := apply(root, 'shop', review_author, args) {
		assert false
	}
	if _ := compact(root, 'shop', review_author, args, refuse_summary) {
		assert false
	}
	assert watch(root, 'shop', id, 5, 100)!.len == 0
	// A writer can race the grant check. Its commit must be the only one
	// visible at revision six, and the old selection must never rebind.
	if _ := compact(root, 'shop', review_author, args, fn [root, id] () ! {
		review_edit(root, id, 5, 'message', {
			'message': json2.Any('New development')
		})!
	}) {
		assert false
	}
	assert watch(root, 'shop', id, 5, 100)!.len == 1
	assert 'contextSummary' !in read_context(root, 'shop', id, 32768)!.as_map()
	revised := review_proposal(root, id, 6)!
	receipt_one := compact(root, 'shop', review_author, revised, fn () ! {})!
	if _ := compact(root, 'shop', review_author, revised, refuse_summary) {
		assert false
	}
	if _ := compact(root, 'shop', 'other@' + sha('other'), revised, fn () ! {}) {
		assert false
	}
	review_edit(root, id, 7, 'message', {
		'message': json2.Any('Another update')
	})!
	assert digest(compact(root, 'shop', review_author, revised, fn () ! {})!) == digest(receipt_one)
	page := read_context_at(root, 'shop', id, 7, 32768)!.as_map()
	assert field(page, 'omittedEntries').int() == 4
	assert field(page, 'entries').as_array().len == 1
	assert str_field(field(page, 'entries').as_array()[0].as_map(), 'message') == 'New development'
	assert !encode(page).contains('Boundary note')
	assert !encode(page).contains('summaryDigest')
	assert field(read_context_at(root, 'shop', id, 6, 32768)!.as_map(), 'entries').as_array().len == 5
	assert field(read_context(root, 'shop', id, 32768)!.as_map(), 'entries').as_array().len == 2
}

fn test_reset_note_replaces_a_summary_and_can_be_summarized_later() ! {
	root := os.join_path(os.temp_dir(), 'summary-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := review_room(root)!
	compact(root, 'shop', review_author, review_proposal(root, id, 5)!, fn () ! {})!
	review_edit(root, id, 6, 'reset', {'message': json2.Any('Continue at checkout')})!
	cleared := read_context(root, 'shop', id, 32768)!.as_map()
	assert 'contextSummary' !in cleared && !encode(cleared).contains('Boundary note')
	assert field(cleared, 'omittedEntries').int() == 0
	assert 'contextSummary' in read_context_at(root, 'shop', id, 6, 32768)!.as_map()
	review_edit(root, id, 7, 'message', {'message': json2.Any('Verify the change')})!
	plan := summary_plan(root, 'shop', id, 8, 1)!.as_map()
	assert field(plan, 'previousThrough').int() == 0 && field(plan, 'through').int() == 1
	assert str_field(field(plan, 'entries').as_array()[0].as_map(), 'message') == 'Continue at checkout'
	compact(root, 'shop', review_author, review_proposal(root, id, 8)!, fn () ! {})!
	after := read_context(root, 'shop', id, 32768)!.as_map()
	assert field(after, 'omittedEntries').int() == 1 && !encode(after).contains('Continue at checkout')
	assert str_field(field(after, 'entries').as_array()[0].as_map(), 'message') == 'Verify the change'
}

fn test_summary_marker_loss_prevents_silent_history_reintroduction() ! {
	root := os.join_path(os.temp_dir(), 'summary-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := review_room(root)!
	proposal := review_proposal(root, id, 5)!
	compact(root, 'shop', review_author, proposal, fn () ! {})!
	snapshot := chord.select_at(root, 'shop', id, 6, ['summary', 'context-summary'])!
	summary := checked_summary(snapshot, 'shop')!
	note := saved_summary(snapshot, summary)!
	assert field(note, 'through').int() == 3
	if _ := saved_summary(chord.Snapshot{ id: id, revision: 6 }, summary) {
		assert false
	}
	mut altered := note.clone()
	altered['message'] = 'Injected replacement'
	broken := chord.Snapshot{ id: id, revision: 6, docs: {
		'context-summary': json2.Any(altered)
	} }
	if _ := saved_summary(broken, summary) {
		assert false
	}
	review_edit(root, id, 6, 'reset', {})!
	cleared := chord.select_docs(root, 'shop', id, ['summary', 'context-summary'])!
	assert 'context-summary' !in cleared.docs
	assert 'compactedThrough' !in checked_summary(cleared, 'shop')!
	review_edit(root, id, 7, 'message', {
		'message': json2.Any('New thread')
	})!
	newer := read_context(root, 'shop', id, 2048)!.as_map()
	assert 'contextSummary' !in newer && field(newer, 'omittedEntries').int() == 0
	assert field(newer, 'entries').as_array().len == 1
	assert str_field(field(read_context_at(root, 'shop', id, 6, 2048)!.as_map(), 'contextSummary').as_map(), 'message') == 'Reviewed handoff'
}

fn test_queued_reset_retires_only_the_new_range_summary() ! {
	root := os.join_path(os.temp_dir(), 'summary-reset-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := review_room(root)!
	compact(root, 'shop', review_author, review_proposal(root, id, 5)!, fn () ! {})!
	job := rand.uuid_v4()
	generate(root, 'shop', review_author, {
		'id': json2.Any(id)
		'revision': 6
		'action': 'generate'
		'requestId': job
		'provider': 'local'
		'prompt': 'Review'
		'policyDigest': sha('policy')
		'contextDigest': sha('context')
	})!
	task := claim(root, 'shop', review_author, id, job)!.as_map()
	review_edit(root, id, 8, 'reset', { 'taskId': json2.Any(job) })!
	respond(root, 'shop', review_author, id, job, str_field(task, 'lease'), {
		'model': json2.Any('local')
		'text': 'Complete'
		'inputTokens': 7
		'outputTokens': 1
	})!
	prior := chord.select_at(root, 'shop', id, 10, ['summary', 'context-summary'])!
	assert 'context-summary' in prior.docs
	assert 'summaryDigest' in field(prior.docs, 'summary').as_map()
	current := chord.select_docs(root, 'shop', id, ['summary', 'context-summary'])!
	assert current.revision == 11 && 'context-summary' !in current.docs
	assert 'summaryDigest' !in field(current.docs, 'summary').as_map()
	assert field(read_context(root, 'shop', id, 32768)!.as_map(), 'entries').as_array().len == 0
}
