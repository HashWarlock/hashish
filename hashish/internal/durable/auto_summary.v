module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, sha, str_field, valid_digest }
import json2

// The host resolves a single synchronous model and supplies all authority.
// The summary call never receives the pending user prompt or product packet.
pub struct AutoSummary {
pub:
	allowed        bool
	pin            string
	context_window i64
	policy         CompactionPolicy
	retry          map[string]json2.Any
	guard          fn () ! @[required]
	packet         fn (map[string]json2.Any, []json2.Any) !string @[required]
	reads          fn (map[string]json2.Any, map[string]json2.Any) !ReadProjection = fn (_ map[string]json2.Any, _ map[string]json2.Any) !ReadProjection {
		return error('Catalog recovery unavailable')
	}
	invoke         fn (map[string]json2.Any) !json2.Any @[required]
}

// A stable internal ID for the child commit. It carries no authority.
// Bind both receipts to the entire authorized turn, including consent.
fn auto_child_id(parent string) string {
	hex := sha('summary-child:' + parent)[7..]
	return hex[..8] + '-' + hex[8..12] + '-8' + hex[13..16] + '-a' + hex[17..20] + '-' + hex[20..32]
}

fn auto_draft(root string, product string, actor string, args map[string]json2.Any, hooks AutoSummary,
	fingerprint string, selection string, keep i64) !SummaryDraft {
	mut input := {
		'action':           json2.Any('draft_summary')
		'id':               field(args, 'id')
		'revision':         field(args, 'revision')
		'requestId':        field(args, 'requestId')
		'hash':             json2.Any(selection)
		'keepRecentTokens': json2.Any(keep)
		'provider':         field(args, 'provider')
	}
	if 'modelId' in args { input['modelId'] = field(args, 'modelId') }
	if 'thinkingLevel' in args { input['thinkingLevel'] = field(args, 'runThinkingLevel') }
	d := prepare_summary(root, product, actor, hooks.pin, input, hooks.guard, SummaryRetry{})!
	// Manual draft replay and cancellation must never be able to retrieve
	// or redirect this request, even when given the same public UUID.
	return SummaryDraft{
		...d
		key:         'automatic-' + str_field(args, 'requestId')
		fingerprint: sha(d.fingerprint + ':' + fingerprint)
	}
}

// Read both receipts and the head together, releasing the read transaction
// before any provider work. A concurrent commit cannot split a receipt pair.
fn auto_snapshot(root string, product string, id string, request string, fingerprint string,
	revision int) !(chord.Snapshot, bool) {
	mut view := chord.read_view(root)!
	defer { view.close() }
	parent := view.lookup(product, id, request, fingerprint)!
	child := view.lookup(product, id, auto_child_id(request), sha('summary:' + fingerprint))!
	if parent.duplicate || child.duplicate {
		if !parent.duplicate || !child.duplicate || parent.revision != revision + 2
			|| child.revision != revision + 1 {
			return error('Inconsistent compacted turn')
		}
		return chord.Snapshot{}, true
	}
	snapshot := view.select_docs(product, id, ['summary', 'pins', 'context-summary'])!
	if snapshot.revision != revision { return error('Revision conflict') }
	return snapshot, false
}

// Start one blocking child at a reviewed cut. A completed private result
// survives process loss between provider acceptance and public placement.
// The room receives both revisions in one transaction or neither.
pub fn auto_compact(root string, product string, actor string, args map[string]json2.Any,
	hooks AutoSummary) !json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	choice := field(args, 'autoCompact')
	if choice !is map[string]json2.Any || choice.as_map().keys().any(it !in ['hash', 'share',
		'overflowTaskId']) || !hooks.allowed
		|| !hooks.policy.enabled || !valid_digest(hooks.pin)
		|| !contracts.summary_budget(hooks.context_window, hooks.policy.reserve_tokens,
			hooks.policy.keep_recent_tokens, hooks.policy.background_tokens) {
		return error('Automatic compaction unavailable')
	}
	selection := str_field(choice.as_map(), 'hash')
	consent := field(choice.as_map(), 'share') == json2.Any(true)
	immediate := args.keys().all(it in ['id', 'revision', 'requestId', 'provider', 'prompt', 'modelId',
		'thinkingLevel', 'runThinkingLevel', 'autoCompact'])
	if !immediate || !consent || !valid_digest(selection) {
		return error('Expected consent for the reviewed summary and one immediate prompt')
	}
	mut turn := map[string]json2.Any{}
	for key, val in args {
		if key != 'autoCompact' { turn[key] = val }
	}
	turn['action'] = 'generate'
	turn['policyDigest'] = hooks.pin
	if hooks.retry.len > 0 { turn['retryPolicy'] = hooks.retry.clone() }
	revision := number(field(args, 'revision'))!
	if revision < 1 || revision > 2147483645 { return error('Invalid Vroom revision') }
	id := str_field(args, 'id')
	request := str_field(args, 'requestId')
	validate_id(id)!
	validate_id(request)!
	child := auto_child_id(request)
	if request == child { return error('Invalid request ID') }
	hooks.guard()!
	overflow_id := str_field(choice.as_map(), 'overflowTaskId')
	mut recovery := OverflowTurn{}
	if 'overflowTaskId' in choice.as_map() {
		recovery = overflow_turn(root, product, actor, id, revision, overflow_id, hooks)!
		if request == overflow_id { return error('Expected a fresh request ID') }
		for name in ['provider', 'prompt', 'modelId', 'thinkingLevel', 'runThinkingLevel'] {
			if (name in args) != (name in recovery.task) || field(args, name) != field(recovery.task, name) {
				return error('Review the original generation')
			}
		}
	}
	// overflow_turn already rebuilt and verified the input at its original
	// revision. Recheck the same packet in the atomic placement guard.
	original := if overflow_id == '' {
		read_context_at(root, product, id, revision, 32768)!.as_map()
	} else {
		recovery.original
	}
	origin := if overflow_id == '' {
		hooks.packet(original, [])!
	} else {
		str_field(recovery.task, 'contextDigest')
	}
	turn['contextDigest'] = origin
	validate(turn, 'generate')!
	fingerprint := digest(json2.Any({
		'actor':   json2.Any(actor)
		'product': product
		'policy':  hooks.pin
		'turn':    args
		'origin':  origin
	}))
	snapshot, replay := auto_snapshot(root, product, id, request, fingerprint, revision)!
	if replay {
		hooks.guard()!
		return compact_receipt(product, turn, revision + 2, overflow_id)
	}
	summary := checked_summary(snapshot, product)!
	idle := field(summary, 'archived') == json2.Any(false) && number(field(summary, 'activeTasks'))! == 0
	pressure := if overflow_id != '' {
		recovery.pressure
	} else {
		context_pressure(root, product, id, revision, str_field(args, 'prompt'), hooks.context_window, hooks.policy)!
	}
	keep := if overflow_id == '' { hooks.policy.keep_recent_tokens } else { recovery.keep }
	draft := auto_draft(root, product, actor, turn, hooks, fingerprint, selection, keep)!
	// On recovery the original question is retained in history, but will
	// only be sent as the prompt. Count it once, on either path.
	retained := draft.retained - if overflow_id == '' { i64(0) } else { pressure.prompt_tokens }
	if retained <= 0 { return error('Invalid retained context') }
	through := number(field(draft.metadata, 'through'))!
	if !contracts.automatic_summary_allowed(hooks.allowed, consent, immediate, pressure.status == 'blocking' || overflow_id != '',
		idle, through == pressure.through && str_field(draft.metadata, 'hash') == selection) {
		return error('Review the blocking context selection')
	}
	available := hooks.context_window - hooks.policy.reserve_tokens
	// Refuse impossible single-cut requests before incurring provider cost.
	minimum := compaction_estimate(compaction_units(summary_prefix_text + 'x' + summary_suffix_text))
	if !contracts.automatic_summary_ready(revision, pressure.previous_through, through, pressure.total,
		summary_token_sum(retained, minimum)!, pressure.prompt_tokens, available) {
		return error('More context review required')
	}
	response := draft.run(hooks.invoke)!.as_map()
	message := str_field(response, 'text')
	marker := compaction_estimate(compaction_units(summary_prefix_text + message + summary_suffix_text))
	if !contracts.automatic_summary_ready(revision, pressure.previous_through, through, pressure.total,
		summary_token_sum(retained, marker)!, pressure.prompt_tokens, available) {
		return error('More context review required')
	}
	return draft.publish_turn(snapshot, actor, message, fingerprint, hooks, original, recovery, keep, mut turn)
}

// Build both revisions privately. Recreate the generation packet at the
// summary revision so that normal lease, retry and release checks can
// reproduce it without any special handling for an automatic summary.
fn (draft SummaryDraft) publish_turn(snapshot chord.Snapshot, actor string, message string,
	fingerprint string, hooks AutoSummary, original map[string]json2.Any, recovery OverflowTurn, keep i64, mut turn map[string]json2.Any) !json2.Any {
	root := draft.root
	product := draft.product
	id := snapshot.id
	revision := snapshot.revision
	request := str_field(turn, 'requestId')
	origin := str_field(turn, 'contextDigest')
	child := auto_child_id(request)
	child_fingerprint := sha('summary:' + fingerprint)
	mut summary := checked_summary(snapshot, product)!
	mut note := {
		'action':           json2.Any('compact')
		'actor':            json2.Any(actor)
		'at':               json2.Any(timestamp())
		'requestId':        json2.Any(child)
		'message':          json2.Any(message)
		'keepRecentTokens': json2.Any(keep)
		'hash':             field(draft.metadata, 'hash')
		'automatic':        json2.Any(true)
		'provider':         field(turn, 'provider')
	}
	mut first := map[string]json2.Any{}
	store_summary(root, product, snapshot, note.clone(), mut summary, mut note, mut first)!
	if stage_entry(root, product, revision, mut summary, mut note, mut first)!.len != 0 {
		return error('Unexpected compaction retirement')
	}
	mid := chord.Snapshot{id, revision + 1, first}
	overflow_id := str_field(recovery.task, 'id')
	input := if overflow_id == '' {
		snapshot
	} else {
		chord.select_at(root, product, id, recovery.input, ['summary', 'pins', 'context-summary'])!
	}
	room := summarized_room(root, product, input, mid)!
	attached := recovery.attached
	source := recovery.task
	packet := hooks.projection(room, attached, source, false)!
	turn['contextDigest'] = packet.base
	turn['revision'] = revision + 1
	validate(turn, 'generate')!
	mut entry := if overflow_id == '' {
		turn.clone()
	} else {
		{
			'requestId': json2.Any(request)
		}
	}
	entry.delete('id')
	entry['actor'] = actor
	entry['at'] = timestamp()
	mut second := map[string]json2.Any{}
	mut next := checked_summary(mid, product)!
	if overflow_id == '' {
		edit_task(root, product, mid, mut next, mut entry, mut second)!
	} else {
		stage_resume(root, product, recovery, turn, packet.hashes, mut next, mut entry, mut second)!
	}
	if stage_entry(root, product, revision + 1, mut next, mut entry, mut second)!.len != 0 {
		return error('Unexpected generation retirement')
	}
	committed := chord.commit_pair(root, product, id, revision,
		chord.PairWrite{child, child_fingerprint, first}, chord.PairWrite{request, fingerprint, second},
		fn [hooks, room, packet, origin, original, attached, source] () ! {
			hooks.guard()!
			if hooks.projection(original, attached, source, true)!.base != origin
				|| hooks.projection(room, attached, source, false)! != packet {
				return error('Generation context changed')
			}
		})!
	return compact_receipt(product, turn, committed.revision, overflow_id)
}
