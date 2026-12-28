module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field }
import json2
import time

fn timestamp() string {
	return time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
}

fn checked_summary(snapshot chord.Snapshot, product string) !map[string]json2.Any {
	if snapshot.revision == 0 { return error('Unknown Vroom') }
	summary := field(snapshot.docs, 'summary').as_map()
	if str_field(summary, 'product') != product || str_field(summary, 'id') != snapshot.id
		|| number(field(summary, 'revision'))! != snapshot.revision {
		return error('Inconsistent Vroom snapshot')
	}
	if 'hasResetMessage' in summary && (field(summary, 'hasResetMessage') != json2.Any(true)
		|| number(field(summary, 'resetRevision'))! < 2 || number(field(summary, 'resetRevision'))! > snapshot.revision
		|| number(field(summary, 'messageCount'))! == 0) {
		return error('Inconsistent Vroom continuation')
	}
	return summary.clone()
}

fn initial(product string, id string, actor string, at string) map[string]json2.Any {
	return {
		'id':            json2.Any(id)
		'product':       json2.Any(product)
		'createdAt':     json2.Any(at)
		'createdBy':     json2.Any(actor)
		'archived':      json2.Any(false)
		'resetRevision': json2.Any(0)
		'answerRevision': json2.Any(0)
		'messageCount':  json2.Any(0)
		'pinCount':      json2.Any(0)
		'activeTasks':   json2.Any(0)
	}
}

// One immutable entry per successful commit, including intermediate task
// checkpoints. Neither failed proposals nor uncommitted work reach readers.
fn commit_entry(root string, product string, fingerprint string, revision int, mut summary map[string]json2.Any,
	mut entry map[string]json2.Any, mut put map[string]json2.Any) !chord.Receipt {
	return commit_entry_checked(root, product, fingerprint, revision, mut summary, mut entry, mut put,
		fn () ! {})!
}

fn commit_entry_checked(root string, product string, fingerprint string, revision int, mut summary map[string]json2.Any,
	mut entry map[string]json2.Any, mut put map[string]json2.Any, guard fn () !, intent chord.DeliveryIntent) !chord.Receipt {
	remove := stage_entry(root, product, revision, mut summary, mut entry, mut put)!
	return chord.commit_checked(root, product, str_field(summary, 'id'), revision, str_field(entry, 'requestId'),
		fingerprint, put, remove, guard, intent)!
}

// Build the same ordinal, queue and attention projections for both a
// single append and the two revisions of a compacted turn.
fn stage_entry(root string, product string, revision int, mut summary map[string]json2.Any,
	mut entry map[string]json2.Any, mut put map[string]json2.Any) ![]string {
	if revision >= 2147483647 || ('resetTaskId' in summary && revision >= 2147483645) {
		return error('Vroom revision exhausted')
	}
	next := revision + 1
	ensure_attention(root, product, mut summary)!
	update_attention(mut summary, entry, next)
	stage_empty_turn(revision, mut summary, entry, mut put)!
	// A continuation belongs to the reset commit itself. Chord retains
	// pre-reset versions of the ordinal index for old forks.
	if contracts.vroom_message(str_field(entry, 'action'), 'message' in entry, false,
		number(field(summary, 'resetRevision'))!, next) {
		count := number(field(summary, 'messageCount'))!
		if count == 2147483647 { return error('Vroom message count exhausted') }
		summary['messageCount'] = count + 1
		put['message-' + (count + 1).str()] = next
	}
	entry['revision'] = next
	if independent_queue(summary, revision) {
		summary['independentAt'] = next
	} else {
		summary.delete('independentAt')
	}
	summary['revision'] = next
	summary['entryCount'] = next
	summary['updatedAt'] = field(entry, 'at')
	summary['updatedBy'] = field(entry, 'actor')
	put['entry-' + next.str()] = entry
	put['summary'] = summary
	mut remove := []string{}
	if str_field(entry, 'action') == 'reset' && 'compactedThrough' in summary {
		summary.delete('compactedThrough')
		summary.delete('summaryDigest')
		remove << 'context-summary'
		put['summary'] = summary
	}
	if str_field(entry, 'action') in ['remove_file', 'move_file'] {
		remove << file_key(str_field(entry, 'path'))
	}
	if str_field(entry, 'action') == 'set_provider' && default_provider_key !in put {
		remove << default_provider_key
	}
	if str_field(entry, 'action') == 'set_compaction' && profile_key !in put {
		remove << profile_key
	}
	return remove
}

fn receipt(product string, args map[string]json2.Any, revision int) json2.Any {
	mut value := {
		'id':        field(args, 'id')
		'product':   json2.Any(product)
		'requestId': field(args, 'requestId')
		'action':    field(args, 'action')
		'revision':  json2.Any(revision)
	}
	if str_field(args, 'action') == 'reset' && 'taskId' in args { value['action'] = 'queue_reset' }
	if str_field(args, 'action') in ['submit', 'generate'] {
		value['taskId'] = field(args, 'requestId')
		if 'afterTaskId' in args { value['afterTaskId'] = field(args, 'afterTaskId') }
	} else if 'taskId' in args {
		value['taskId'] = field(args, 'taskId')
	}
	return value
}

fn edit_pins(current []json2.Any, entry map[string]json2.Any) ![]json2.Any {
	target := str_field(entry, 'target')
	mut pins := current.filter(str_field(it.as_map(), 'target') != target)
	if str_field(entry, 'action') == 'pin' {
		if pins.len >= 64 { return error('Vroom pin limit reached') }
		pins << json2.Any({
			'target': json2.Any(target)
			'hash':   field(entry, 'hash')
		})
	} else if pins.len == current.len {
		return error('Target is not pinned')
	}
	return pins
}

// Fork history stays immutable in the source. Snapshot pins, provider and
// lifecycle files at the same revision. Running tasks never change owners.
fn fork(root string, product string, entry map[string]json2.Any, mut summary map[string]json2.Any,
	mut put map[string]json2.Any) ![]json2.Any {
	source_id := str_field(entry, 'sourceId')
	source_revision := number(field(entry, 'sourceRevision'))!
	key := tool_key(str_field(entry, 'actor'))
	source := chord.select_at(root, product, source_id, source_revision,
		['summary', 'pins', manifest_key, 'context-summary', default_provider_key, profile_key, key])!
	if key in source.docs {
		saved_names(field(source.docs, key))!
		put[key] = field(source.docs, key)
	}
	mut parent := checked_summary(source, product)!
	if profile_key in source.docs {
		profile_selection(source)!
		put[profile_key] = field(source.docs, profile_key)
	}
	if default_provider_key in source.docs {
		saved_provider(source)!
		put[default_provider_key] = field(source.docs, default_provider_key)
	}
	ensure_attention(root, product, mut parent)!
	if number(field(parent, 'answerRevision'))! > 0 { summary['answerRevision'] = 1 }
	depth := field(parent, 'forkDepth').int()
	if depth >= 16 { return error('Vroom fork depth exceeded') }
	summary['forkDepth'] = depth + 1
	summary['sourceId'] = source_id
	summary['sourceRevision'] = source_revision
	summary['messageCount'] = field(parent, 'messageCount')
	projection := saved_summary(source, parent)!
	if projection.len > 0 {
		summary['compactedThrough'] = field(projection, 'through')
		summary['summaryDigest'] = field(parent, 'summaryDigest')
		put['context-summary'] = projection
	}
	fork_files(root, product, source, mut put)!
	return field(source.docs, 'pins').as_array()
}

// A reader may be several previews behind a live worker. Cancellation is
// valid only across progress events for that same attempt. A new claim,
// unrelated edit or settlement still requires a fresh room revision.
fn only_previews(root string, product string, id string, task_id string, since int, head int) !bool {
	if since < 1 || since >= head || head - since > 300 { return false }
	mut offset := since
	for offset < head {
		count := if head - offset > 256 { 256 } else { head - offset }
		mut keys := []string{cap: count}
		for i in 1 .. count + 1 { keys << 'entry-' + (offset + i).str() }
		snapshot := chord.select_at(root, product, id, head, keys)!
		for i in 1 .. count + 1 {
			event := committed_entry(snapshot.docs, offset + i)!
			if str_field(event, 'action') != 'preview' || str_field(event, 'taskId') != task_id {
				return false
			}
		}
		offset += count
	}
	return true
}

fn write(root string, product string, actor string, args map[string]json2.Any, operation string) !json2.Any {
	return write_attempt(root, product, actor, args, operation, 7, fn () ! {})!
}

fn write_attempt(root string, product string, actor string, args map[string]json2.Any, operation string,
	retries int, guard fn () !, hooks GenerationHooks) !json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	uploading := operation == 'upload'
	if uploading && str_field(args, 'action') != 'put_file' { return error('Expected a file upload') }
	requested := validate(args, if uploading { 'apply' } else { operation })!
	id := str_field(args, 'id')
	request := str_field(args, 'requestId')
	action := str_field(args, 'action')
	mut intent_fields := {
		'actor':   json2.Any(actor)
		'product': json2.Any(product)
		'args':    json2.Any(args)
	}
	// Preserve ordinary write receipts and separate create-only intent.
	if uploading { intent_fields['upload'] = true }
	fingerprint := digest(json2.Any(intent_fields))
	// Read only the working set. A long transcript does not increase the
	// amount of history read to append a message.
	mut names := ['summary']
	if action in ['put_file', 'move_file', 'remove_file', 'edit_file', 'comment_file'] {
		names << manifest_key
		path := str_field(args, 'path')
		if action != 'put_file' || path.ends_with('.md') { names << file_key(path) }
	}
	if action in ['pin', 'unpin'] { names << 'pins' }
	if action == 'generate' && 'attachments' in args {
		names << attachment_documents(field(args, 'attachments'))
	}
	if action in ['abort', 'release'] { names << 'task-' + str_field(args, 'taskId') }
	snapshot := chord.select_docs(root, product, id, names)!
	revision := snapshot.revision
	if revision != requested {
		// A lost reply is replayable after other writers have advanced the
		// revision. Chord checks again inside the transaction for races.
		prior := chord.lookup(root, product, id, request, fingerprint)!
		if prior.duplicate {
			if uploading || action in ['compact', 'set_provider', 'set_compaction', 'generate'] { guard()! }
			return receipt(product, args, prior.revision)
		}
		if action != 'abort' || !only_previews(root, product, id, str_field(args, 'taskId'), requested, revision)! {
			return error('Revision conflict')
		}
	}
	if revision == max_int { return error('Vroom revision exhausted') }
	at := timestamp()
	mut summary := if revision == 0 { initial(product, id, actor, at) } else { checked_summary(snapshot, product)! }
	busy := field(summary, 'activeTasks').int() > 0
	queued_reset := action == 'reset' && 'taskId' in args
	if !queued_reset && !contracts.durable_transition(action, revision, field(summary, 'archived').bool(), busy) {
		return error('Invalid Vroom state for operation')
	}
	if 'resetTaskId' in summary && (action == 'submit' || (action == 'generate' && 'afterTaskId' !in args)) {
		return error('A queued reset requires a dependent follow-up')
	}
	mut entry := map[string]json2.Any{}
	for key, value in args {
		// Settings and file bodies belong only to their versioned documents.
		// The request fingerprint still covers them to reject altered retries.
		if action in ['set_provider', 'set_compaction'] && key in ['provider', 'profile', 'modelId', 'thinkingLevel', 'runThinkingLevel'] {
			continue
		}
		if key !in ['id', 'content', 'edits', 'comments', 'toolNames', 'selectionDigest'] { entry[key] = value }
	}
	entry['actor'] = actor
	entry['at'] = at
	mut put := map[string]json2.Any{}
	match action {
		'create', 'fork', 'rename' {
			summary['title'] = field(entry, 'title')
			if action == 'fork' {
				pins := fork(root, product, entry, mut summary, mut put)!
				summary['pinCount'] = pins.len
				put['pins'] = pins
			} else if action == 'create' {
				put['pins'] = []json2.Any{}
			}
		}
		'message' {}
		'tool_search', 'clear_tools' {
			saved_names(field(args, 'toolNames'))!
			put[tool_key(actor)] = field(args, 'toolNames')
			// An edit wins over an older prompt, even a clear of an empty selection.
			put[tool_edit_key(actor)] = revision + 1
			guard()!
		}
		'set_compaction' {
			if str_field(args, 'profile') != '' {
				put[profile_key] = {
					'provider': field(args, 'provider')
					'profile':  field(args, 'profile')
				}
			}
		}
		'set_provider' {
			provider := str_field(args, 'provider')
			if 'modelId' in args {
				mut choice := map[string]json2.Any{}
				for key in choice_fields(args) { choice[key] = field(args, key) }
				put[default_provider_key] = choice
			} else if provider != '' {
				put[default_provider_key] = provider
			}
			guard()!
		}
		'compact' {
			store_summary(root, product, snapshot, args, mut summary, mut entry, mut put)!
			guard()!
		}
		'put_file', 'move_file', 'remove_file' {
			if uploading {
				manifest := file_manifest(snapshot)!
				if !contracts.prompt_upload_base(requested, revision, !field(summary, 'archived').bool(),
					manifest.len, str_field(args, 'path') in manifest) {
					return error('Expected an unused Vroom file path')
				}
			}
			edit_files(snapshot, args, mut entry, mut put)!
		}
		'edit_file', 'comment_file' {
			review_document(product, snapshot, args, mut entry, mut put)!
		}
		'pin', 'unpin' {
			pins := edit_pins(field(snapshot.docs, 'pins').as_array(), entry)!
			summary['pinCount'] = pins.len
			put['pins'] = pins
		}
		'reset' {
			if queued_reset {
				queue_reset(root, product, snapshot, args, mut summary, mut entry, mut put)!
			} else {
				reset_range(revision + 1, 'message' in entry, mut summary, mut put)
			}
		}
		'archive', 'restore' {
			summary['archived'] = action == 'archive'
		}
		'release' { release_wait(snapshot, entry, mut put, hooks)! }
		'submit', 'generate', 'abort' {
			edit_task(root, product, snapshot, mut summary, mut entry, mut put)!
			if action == 'generate' { guard()! }
		}
		else { return error('Unsupported Vroom operation') }
	}
	// Check summary and upload publication again under the writer lock. Other operations
	// may have mutating guards and must keep them outside the transaction.
	commit_guard := if uploading || action in ['compact', 'set_compaction'] { guard } else { fn () ! {} }
	intent := hooks.cancel_intent(snapshot, actor, str_field(args, 'taskId'), action, '')!
	committed := commit_entry_checked(root, product, fingerprint, revision, mut summary, mut entry,
		mut put, commit_guard, intent) or {
		if action == 'abort' && retries > 0 && err.msg() == 'Revision conflict' {
			return write_attempt(root, product, actor, args, operation, retries - 1, guard, hooks)!
		}
		return err
	}
	if action == 'abort' && !committed.duplicate && intent.item == '' {
		previous := field(snapshot.docs, 'task-' + str_field(args, 'taskId')).as_map()
		if 'providerTicket' in previous { hooks.retire(product, id, previous) }
	}
	if !committed.duplicate { hooks.deliver_cancel(root, product, id, intent) }
	// Another writer can win with this same request during the first
	// guard. Reauthorize the resulting replay as on the lookup path.
	if committed.duplicate && (uploading || action in ['compact', 'set_provider', 'set_compaction', 'generate']) { guard()! }
	return receipt(product, args, committed.revision)
}

pub fn upload(root string, product string, actor string, args map[string]json2.Any, guard fn () !) !json2.Any {
	return write_attempt(root, product, actor, args, 'upload', 0, guard)!
}

pub fn apply(root string, product string, actor string, args map[string]json2.Any) !json2.Any {
	return write(root, product, actor, args, 'apply')!
}

// Change the provider default for future prompts only. A queued, running
// or held task retains its own approved provider and policy snapshot.
pub fn set_provider(root string, product string, actor string, args map[string]json2.Any, guard fn () !) !json2.Any {
	return write_attempt(root, product, actor, args, 'set_provider', 0, guard)!
}
