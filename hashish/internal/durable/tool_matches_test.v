module durable

import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, sha, str_field }
import hashish.internal.vroom
import json2
import os
import rand
import time

const match_user = sha('catalog user')
const match_actor = 'mapper@' + match_user

struct MatchCase {
	id     string
	job    string
	lease  string
	packet map[string]json2.Any
	until  i64
	cut    int
}

fn match_edit(id string, action string, revision int) map[string]json2.Any {
	return {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  revision
		'action':    action
	}
}

fn match_setup(root string, prior []string, found []string, consent bool) !MatchCase {
	id := rand.uuid_v4()
	mut init := match_edit(id, 'create', 0)
	init['title'] = 'Catalog'
	apply(root, 'shop', match_actor, init)!
	allow := fn () ! {}
	if prior.len > 0 {
		mut load := match_edit(id, 'tool_search', 1)
		load['query'] = 'catalog'
		load['limit'] = prior.len
		save_tool_names(root, 'shop', match_actor, load, prior, json2.null, allow)!
	}
	rev := if prior.len > 0 { 2 } else { 1 }
	mut args := match_edit(id, 'generate', rev)
	args['prompt'] = 'Find the repository'
	args['provider'] = 'local'
	args['contextDigest'] = sha('context')
	args['policyDigest'] = sha('policy')
	args['includeTools'] = true
	args['allowToolCalls'] = true
	args['allowToolSearch'] = true
	args['toolSearchDigest'] = sha('eligible')
	args['toolCallLimit'] = 3
	if consent { args['saveToolMatches'] = true }
	job := str_field(args, 'requestId')
	generate(root, 'shop', match_actor, args)!
	mut altered := args.clone()
	if consent { altered.delete('saveToolMatches') } else { altered['saveToolMatches'] = true }
	if _ := generate(root, 'shop', match_actor, altered) { assert false }
	claimed := claim(root, 'shop', match_actor, id, job)!.as_map()
	lease := str_field(claimed, 'lease')
	intent := tool_intent(root, 'shop', match_actor, id, job, lease, match_proposal('call_1'))!
	detail := field(intent.as_map(), 'toolIntent').as_map()
	mut aliases := ['tool_search']
	aliases << found
	packet := vroom.with_tool_result({
		'toolMode':         json2.Any('read')
		'toolCallLimit':    3
		'toolSearchDigest': sha('eligible')
		'modelTools':       aliases.map(json2.Any({'name': json2.Any(it)}))
	}, detail, 'Untrusted text cannot add another alias.')!
	expiry := next_tool_result(root, 'shop', match_actor, id, job, lease, digest(packet),
		str_field(detail, 'requestId'))!
	return MatchCase{id, job, lease, packet.as_map(), expiry, rev + 4}
}

fn match_proposal(id string) map[string]json2.Any {
	return {
		'name':         json2.Any('tool_search')
		'id':           id
		'model':        'demo'
		'arguments':    '{"query":"catalog"}'
		'inputTokens':  11
		'outputTokens': 3
	}
}

fn match_selection(root string, id string, actor string, revision int) ![]string {
	_, selected := tool_names(root, 'shop', actor, id, revision)!
	return selected
}

fn test_match_load_cuts_recover_and_fork_without_propagating_authority() ! {
	root := os.join_path(os.temp_dir(), 'matches-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	t := match_setup(root, ['old'], ['find', 'old', 'brief'], true)!
	allow := fn () ! {}
	deny := fn () ! { return error('Revoked') }
	peer := 'mapper@' + sha('other user')
	assert match_selection(root, t.id, match_actor, 0)! == ['old']
	if _ := save_tool_matches(root, 'shop', peer, t.id, t.job, t.lease, t.packet, allow) { assert false }
	if _ := save_tool_matches(root, 'shop', match_actor, t.id, t.job, t.lease, t.packet, deny) { assert false }
	mut forged := t.packet.clone()
	forged['extra'] = 'unapproved'
	if _ := save_tool_matches(root, 'shop', match_actor, t.id, t.job, t.lease, forged, allow) { assert false }
	// Crash at the result, before the selection update.
	resumed := checkpoint(root, 'shop', match_actor, t.id, t.job, .claim, '', {}, false, t.until)!.as_map()
	lease := str_field(resumed, 'lease')
	if _ := save_tool_matches(root, 'shop', match_actor, t.id, t.job, t.lease, t.packet, allow) { assert false }
	assert save_tool_matches(root, 'shop', match_actor, t.id, t.job, lease, t.packet, allow)!
	assert !save_tool_matches(root, 'shop', match_actor, t.id, t.job, lease, t.packet, allow)!
	loaded := t.cut + 2
	assert match_selection(root, t.id, match_actor, loaded)! == ['old', 'find', 'brief']
	assert match_selection(root, t.id, peer, 0)!.len == 0
	assert match_selection(root, t.id, 'master@' + match_user, 0)!.len == 0
	for cut in [t.cut, loaded] {
		for actor in [match_actor, peer] {
			mut fork_args := match_edit(rand.uuid_v4(), 'fork', 0)
			fork_args['sourceId'] = t.id
			fork_args['sourceRevision'] = cut
			fork_args['title'] = 'Inspect'
			apply(root, 'shop', actor, fork_args)!
			child := str_field(fork_args, 'id')
			assert match_selection(root, child, peer, 0)!.len == 0
			expected := if actor == peer { []string{} } else if cut == t.cut { ['old'] } else { ['old', 'find', 'brief'] }
			assert match_selection(root, child, match_actor, 0)! == expected
		}
	}
	// A second crash after the selection commit cannot publish another load.
	recovered := checkpoint(root, 'shop', match_actor, t.id, t.job, .claim, '', {}, false,
		field(resumed, 'leaseUntil').i64())!.as_map()
	final_lease := str_field(recovered, 'lease')
	assert !save_tool_matches(root, 'shop', match_actor, t.id, t.job, final_lease, t.packet, allow)!
	assert field(usage(root, 'shop', match_user)!.as_map(), 'responses').int() == 1
	second := next_tool_intent(root, 'shop', match_actor, t.id, t.job, final_lease,
		match_proposal('call_2'), digest(t.packet))!
	detail := field(second.as_map(), 'toolIntent').as_map()
	mut more := t.packet.clone()
	more['modelTools'] = ['tool_search', 'find', 'old', 'brief', 'open_record'].map(json2.Any({'name': json2.Any(it)}))
	next := vroom.with_tool_result(more, detail, 'More matches')!
	next_tool_result(root, 'shop', match_actor, t.id, t.job, final_lease, digest(next), str_field(detail, 'requestId'))!
	if _ := save_tool_matches(root, 'shop', match_actor, t.id, t.job, final_lease, t.packet, allow) { assert false }
	assert save_tool_matches(root, 'shop', match_actor, t.id, t.job, final_lease, next.as_map(), allow)!
	assert match_selection(root, t.id, match_actor, 0)! == ['old', 'find', 'brief', 'open_record']
	respond(root, 'shop', match_actor, t.id, t.job, final_lease, {
		'model': json2.Any('demo')
		'text': 'Done'
		'inputTokens': 9
		'outputTokens': 2
	})!
	assert field(usage(root, 'shop', match_user)!.as_map(), 'responses').int() == 3
	events := watch(root, 'shop', t.id, t.cut, 64)!
	assert events.filter(str_field(it.as_map(), 'action') == 'tool_load').len == 2
	for shared in [encode(read(root, 'shop', t.id)!), encode(events)] {
		for secret in ['saveToolMatches', 'toolSearchDigest', 'open_record', 'Untrusted text', 'call_2', tool_key(match_actor)] {
			assert !shared.contains(secret), secret
		}
	}
	view := read(root, 'shop', t.id)!.as_map()
	reset := match_edit(t.id, 'reset', field(view, 'revision').int())
	apply(root, 'shop', match_actor, reset)!
	assert match_selection(root, t.id, match_actor, 0)! == ['old', 'find', 'brief', 'open_record']
}

fn test_matches_respect_manual_edits_concurrent_clears_and_consent() ! {
	root := os.join_path(os.temp_dir(), 'matches-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	allow := fn () ! {}
	for found in [['find'], []string{}] {
		same := match_setup(root, ['find'], found, true)!
		assert !save_tool_matches(root, 'shop', match_actor, same.id, same.job, same.lease, same.packet, allow)!
		assert watch(root, 'shop', same.id, same.cut, 8)!.len == 0
	}
	off := match_setup(root, [], ['find'], false)!
	if _ := save_tool_matches(root, 'shop', match_actor, off.id, off.job, off.lease, off.packet, allow) { assert false }
	for prior in [['find'], []string{}] {
		t := match_setup(root, prior, ['open_record'], true)!
		// Simulate an explicit clear between snapshot and commit, even
		// when both the old and new selections are empty.
		guard := fn [root, t, allow] () ! {
			clear := match_edit(t.id, 'clear_tools', t.cut)
			save_tool_names(root, 'shop', match_actor, clear, [], json2.null, allow)!
		}
		assert !save_tool_matches(root, 'shop', match_actor, t.id, t.job, t.lease, t.packet, guard)!
		assert !save_tool_matches(root, 'shop', match_actor, t.id, t.job, t.lease, t.packet, allow)!
		assert match_selection(root, t.id, match_actor, 0)!.len == 0
		assert watch(root, 'shop', t.id, t.cut, 8)!.len == 1
	}
	// The approval can change while SQLite is waiting for the writer
	// lock. Reject the staged receipt and every document together.
	staged := match_setup(root, [], ['find'], true)!
	seen := os.join_path(root, 'guard-check')
	final_deny := fn [root, staged, seen] () ! {
		if os.exists(seen) {
			assert match_selection(root, staged.id, match_actor, 0)!.len == 0
			return error('Access revoked before commit')
		}
		os.write_file(seen, 'first check')!
	}
	if _ := save_tool_matches(root, 'shop', match_actor, staged.id, staged.job, staged.lease, staged.packet, final_deny) {
		assert false
	} else {
		assert err.msg() == 'Access revoked before commit', err.msg()
	}
	assert watch(root, 'shop', staged.id, staged.cut, 8)!.len == 0
	assert match_selection(root, staged.id, match_actor, 0)!.len == 0
	assert save_tool_matches(root, 'shop', match_actor, staged.id, staged.job, staged.lease, staged.packet, allow)!
	full := []string{len: 32, init: 'tool_' + index.str()}
	possible := []string{len: 31, init: 'choice_' + index.str()}
	bounded := match_setup(root, full[..16], ['choice_1'], true)!
	require_match_capacity(root, 'shop', match_actor, bounded.id, 2, possible, 2)!
	if _ := require_match_capacity(root, 'shop', match_actor, bounded.id, 2, possible, 3) { assert false }
	require_match_capacity(root, 'shop', match_actor, bounded.id, 2, full, 4)!
	limit := match_setup(root, full, ['extra'], true)!
	require_match_capacity(root, 'shop', match_actor, limit.id, 2, [full[0]], 3)!
	if _ := require_match_capacity(root, 'shop', match_actor, limit.id, 2, ['extra'], 3) { assert false }
	if _ := save_tool_matches(root, 'shop', match_actor, limit.id, limit.job, limit.lease, limit.packet, allow) {
		assert false
	}
	assert match_selection(root, limit.id, match_actor, 0)! == full
}

fn test_match_load_contracts() {
	for mask in 0 .. 32 {
		assert contracts.match_receipt((mask & 1) != 0, (mask & 2) != 0, (mask & 4) != 0,
			(mask & 8) != 0, (mask & 16) != 0) == (mask == 31)
	}
	for before in [min_int, -1, 0, 1, 31, 32, 33, max_int] {
		for after in [min_int, -1, 0, 1, 31, 32, 33, max_int] {
			assert contracts.append_matches(2, 1, before, after) == (before >= 0 && before < after && after <= 32)
		}
	}
	assert contracts.append_matches(1, 0, 0, 1)
	assert !contracts.append_matches(0, 0, 0, 1)
	assert !contracts.append_matches(1, 2, 0, 1)
}

fn test_saved_matches_commit_timing() ! {
	if os.getenv('HASHISH_MATCH_SAVE_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'matches-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	prior := []string{len: 24, init: 'prior_' + index.str()}
	found := []string{len: 8, init: 'result_' + index.str()}
	allow := fn () ! {}
	warmup, samples := 10, 100
	mut ns := []i64{cap: samples}
	for i in 0 .. warmup + samples {
		t := match_setup(root, prior, found, true)!
		timer := time.new_stopwatch()
		saved := save_tool_matches(root, 'shop', match_actor, t.id, t.job, t.lease, t.packet, allow)!
		elapsed := timer.elapsed().nanoseconds()
		assert saved && elapsed > 0
		assert match_selection(root, t.id, match_actor, 0)! == model.loaded_tool_names(prior, found)
		assert !save_tool_matches(root, 'shop', match_actor, t.id, t.job, t.lease, t.packet, allow)!
		if i >= warmup { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(json2.encode({
		'prior': json2.Any(prior.len)
		'added': found.len
		'samples': samples
		'warmup': warmup
		'ns': json2.Any(ns.map(json2.Any(it)))
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
	}))
}

fn test_combined_reclaims_a_saved_read_and_appends_only_new_search_results() ! {
	root := os.join_path(os.temp_dir(), 'combined-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	allow := fn () ! {}
	id := rand.uuid_v4()
	mut create := match_edit(id, 'create', 0)
	create['title'] = 'Combined recovery'
	apply(root, 'shop', match_actor, create)!
	mut save := match_edit(id, 'tool_search', 1)
	save['query'] = 'catalog'
	save_tool_names(root, 'shop', match_actor, save, ['find'], json2.null, allow)!
	mut args := match_edit(id, 'generate', 2)
	args['prompt'] = 'Read the directory, then find related tools.'
	args['provider'] = 'local'
	args['contextDigest'] = sha('combined initial packet')
	args['policyDigest'] = sha('policy')
	args['includeTools'] = true
	args['allowToolCalls'] = true
	args['allowToolSearch'] = true
	args['toolCallLimit'] = 2
	args['toolSearchDigest'] = sha('combined scope')
	args['includeSavedTools'] = true
	args['saveToolMatches'] = true
	job := str_field(args, 'requestId')
	receipt := generate(root, 'shop', match_actor, args)!
	mut changed := args.clone()
	changed.delete('includeSavedTools')
	if _ := generate(root, 'shop', match_actor, changed) { assert false }
	started := claim(root, 'shop', match_actor, id, job)!.as_map()
	lease := str_field(started, 'lease')
	mut saved_call := match_proposal('saved_read')
	saved_call['name'] = 'find'
	first := tool_intent(root, 'shop', match_actor, id, job, lease, saved_call)!.as_map()
	one := field(first, 'toolIntent').as_map()
	result := vroom.with_tool_result({
		'toolMode':         json2.Any('read')
		'toolCallLimit':    2
		'toolSearchDigest': sha('combined scope')
		'initialToolCount': 1
		'modelTools':       ['tool_search','find'].map(json2.Any({'name': json2.Any(it)}))
	}, one, 'Directory')!
	expiry := next_tool_result(root, 'shop', match_actor, id, job, lease, digest(result), str_field(one,'requestId'))!
	if _ := save_tool_matches(root, 'shop', match_actor, id, job, lease, result.as_map(), allow) {
		assert false
	}
	// Lose the worker between the saved read and the first search.
	resumed := checkpoint(root, 'shop', match_actor, id, job, .claim, '', {}, false, expiry)!.as_map()
	assert str_field(resumed, 'toolOutputDigest') == digest(result)
	assert field(resumed, 'includeSavedTools').bool()
	assert field(usage(root, 'shop', match_user)!.as_map(), 'responses').int() == 1
	second_lease := str_field(resumed, 'lease')
	search := match_proposal('new_search')
	if _ := next_tool_intent(root, 'shop', match_actor, id, job, lease, search, digest(result)) {
		assert false
	}
	second := next_tool_intent(root, 'shop', match_actor, id, job, second_lease, search, digest(result))!
	two := field(second.as_map(), 'toolIntent').as_map()
	mut expanded := result.as_map().clone()
	expanded['modelTools'] = ['tool_search','find','brief'].map(json2.Any({'name': json2.Any(it)}))
	answer := vroom.with_tool_result(expanded, two, 'Found the brief.')!
	end := next_tool_result(root, 'shop', match_actor, id, job, second_lease, digest(answer), str_field(two,'requestId'))!
	restarted := checkpoint(root, 'shop', match_actor, id, job, .claim, '', {}, false, end)!.as_map()
	last := str_field(restarted, 'lease')
	assert match_selection(root, id, match_actor, 0)! == ['find']
	assert save_tool_matches(root, 'shop', match_actor, id, job, last, answer.as_map(), allow)!
	assert !save_tool_matches(root, 'shop', match_actor, id, job, last, answer.as_map(), allow)!
	assert match_selection(root, id, match_actor, 0)! == ['find','brief']
	if _ := next_tool_intent(root, 'shop', match_actor, id, job, last, match_proposal('extra'), digest(answer)) {
		assert false
	}
	respond(root, 'shop', match_actor, id, job, last, {
		'model': json2.Any('demo')
		'text': 'Ready.'
		'inputTokens': 1
		'outputTokens': 2
	})!
	assert generate(root, 'shop', match_actor, args)! == receipt
	assert field(usage(root, 'shop', match_user)!.as_map(), 'responses').int() == 3
	public_record := encode(read(root, 'shop', id)!)
	for secret in ['includeSavedTools', 'initialToolCount', 'saved_read', 'new_search', 'brief', 'Directory'] {
		assert !public_record.contains(secret), secret
	}
}
