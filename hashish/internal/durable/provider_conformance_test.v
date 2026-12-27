module durable

import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import rand
import time

// The reference names rooms symbolically and identifies a Pi user entry
// by its Vroom revision. A read represents leaving the setting unchanged.
fn test_provider_settings_match_pi_agent_documents() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-provider-settings.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	steps := field(fixture, 'steps').as_array()
	assert steps.len == 100
	root := os.join_path(os.temp_dir(), 'provider-settings-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'reviewer@' + sha('reviewer')
	mut ids := map[string]string{}
	mut writes := 0
	mut clears := 0
	mut pairs := 0
	mut levels := 0
	mut resolved := 0
	mut resets := 0
	for i, item in steps {
		step := item.as_map()
		room := str_field(step, 'room')
		revision := field(step, 'revision').int()
		mut args := field(step, 'input').as_map().clone()
		action := str_field(args, 'action')
		if action in ['create', 'fork'] {
			assert room !in ids && revision == 1
			ids[room] = rand.uuid_v4()
			if action == 'fork' {
				source := str_field(args, 'sourceId')
				args['sourceId'] = ids[source] or { return error('Missing source room') }
			}
		}
		id := ids[room] or { return error('Missing test room') }
		if action != 'read' {
			args['id'] = id
			args['revision'] = revision - 1
			args['requestId'] = rand.uuid_v4()
			receipt := if action == 'set_provider' {
				writes++
				if str_field(args, 'provider') == '' { clears++ }
				if 'modelId' in args { pairs++ }
				set_provider(root, 'shop', actor, args, fn () ! {}) or { return error('set ${i}: ${err}') }
			} else {
				if action == 'reset' { resets++ }
				apply(root, 'shop', actor, args) or { return error('apply ${i}: ${err}') }
			}
			assert field(receipt.as_map(), 'revision').int() == revision
		}
		lookup := provider_setting(root, 'shop', id) or { return error('lookup ${i}: ${err}') }
		narrow := lookup.as_map()
		full := read_with_provider(root, 'shop', id) or { return error('full ${i}: ${err}') }
		view := full.as_map()
		assert str_field(narrow, 'id') == id && str_field(narrow, 'product') == 'shop'
		assert field(narrow, 'archived') == json2.Any(false)
		assert field(narrow, 'revision').int() == revision
		assert field(view, 'revision').int() == revision
		// Explicit off survives independently of the default when omitted.
		public_view := read(root, 'shop', id)!.as_map()
		mut choices := 0
		for key in ['defaultProvider', 'defaultModelId', 'defaultThinkingLevel', 'defaultRunThinkingLevel'] {
			assert key !in public_view
			assert (key in narrow) == (key in step) && (key in view) == (key in step)
			if key in step {
				choices++
				assert field(narrow, key) == field(step, key), 'Lookup ${key} at step ${i}'
				assert field(view, key) == field(step, key), 'Read ${key} at step ${i}'
			}
		}
		if 'defaultThinkingLevel' in step {
			levels++
			if field(step, 'defaultThinkingLevel') != field(step, 'defaultRunThinkingLevel') { resolved++ }
		}
		assert narrow.len == 4 + choices && view.len == public_view.len + choices
		for key, value in public_view {
			assert value == field(view, key)
		}
		for entry in field(public_view, 'entries').as_array() {
			assert 'provider' !in entry.as_map() && 'modelId' !in entry.as_map()
			assert 'thinkingLevel' !in entry.as_map() && 'runThinkingLevel' !in entry.as_map()
		}
	}
	assert ids.len == 22 && writes == 33 && clears == 6 && pairs == 16 && resets == 4
	assert levels == 28 && resolved == 13
}

fn provider_timings(ns []i64) json2.Any {
	assert ns.len == 100
	mut ranked := ns.clone()
	ranked.sort()
	return json2.Any({
		'ns': json2.Any(ns.map(json2.Any(it)))
		'p50Ns': ranked[49]
		'p95Ns': ranked[94]
		'p99Ns': ranked[98]
	})
}

// Alternate two models on one worker and SQLite room. Set includes the
// commit with an always-allow guard. Lookup fetches just the setting
// and room metadata. Read reconstructs the full room including entries.
// Request generation, output checks and sorting are outside all timers.
fn test_provider_settings_benchmark() ! {
	if os.getenv('HASHISH_PROVIDER_SETTINGS_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'provider-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'reviewer@' + sha('reviewer')
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': 0
		'action': 'create'
		'title': 'Provider measurement'
	})!
	mut sets := []i64{cap: 100}
	mut reads := []i64{cap: 100}
	mut lookups := []i64{cap: 100}
	provider := 'worker.operations'
	for i in 0 .. 110 {
		model_id := if i % 2 == 0 { 'operations-fast' } else { 'operations-deep' }
		args := {
			'id': json2.Any(id)
			'requestId': rand.uuid_v4()
			'revision': i + 1
			'action': 'set_provider'
			'provider': provider
			'modelId': model_id
		}
		set_timer := time.new_stopwatch()
		receipt := set_provider(root, 'shop', actor, args, fn () ! {}) or { return error('set ${i}: ${err}') }
		set_ns := set_timer.elapsed().nanoseconds()
		lookup_timer := time.new_stopwatch()
		lookup := provider_setting(root, 'shop', id)!
		lookup_ns := lookup_timer.elapsed().nanoseconds()
		read_timer := time.new_stopwatch()
		result := read_with_provider(root, 'shop', id)!
		read_ns := read_timer.elapsed().nanoseconds()
		view := result.as_map()
		assert lookup.as_map().len == 6
		assert field(lookup.as_map(), 'revision').int() == i + 2
		assert str_field(lookup.as_map(), 'defaultProvider') == provider
		assert str_field(lookup.as_map(), 'defaultModelId') == model_id
		assert field(receipt.as_map(), 'revision').int() == i + 2
		assert field(view, 'revision').int() == i + 2
		assert str_field(view, 'defaultProvider') == provider
		assert str_field(view, 'defaultModelId') == model_id
		assert field(view, 'entries').as_array().len == i + 2
		assert field(view, 'messageCount').int() == 0
		if i >= 10 {
			sets << set_ns
			reads << read_ns
			lookups << lookup_ns
		}
	}
	profiles := profile_timings(root, actor)!
	println(json2.encode({
		'profileWrite': field(profiles, 'profileWrite')
		'profileHistory': field(profiles, 'profileHistory')
		'warmup': json2.Any(10)
		'samples': 100
		'lastRevision': 111
		'set': provider_timings(sets)
		'read': provider_timings(reads)
		'lookup': provider_timings(lookups)
	}))
}

// Reopen an immutable revision after replacing or clearing a profile.
// The write includes the SQLite commit and a no-op authorization guard.
// No model, network, user login or worker lookup is included.
fn profile_timings(root string, actor string) !map[string]json2.Any {
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': 0
		'action': 'create'
		'title': 'Profile measurement'
	})!
	mut writes := []i64{cap: 100}
	mut lookups := []i64{cap: 100}
	profiles := ['guided', 'quiet', '']
	for i in 0 .. 110 {
		profile := profiles[i % 3]
		request := {
			'id': json2.Any(id)
			'requestId': rand.uuid_v4()
			'revision': i + 1
			'action': 'set_compaction'
			'profile': profile
			'provider': if profile == '' { '' } else { 'worker.operations' }
		}
		start := time.new_stopwatch()
		written := set_compaction(root, 'shop', actor, request, fn () ! {})!
		elapsed := start.elapsed().nanoseconds()
		look := time.new_stopwatch()
		previous := compaction_profile(root, 'shop', id, i + 1)!
		load := look.elapsed().nanoseconds()
		assert field(written.as_map(), 'revision').int() == i + 2
		assert previous.profile == profiles[(i + 2) % 3]
		if i >= 10 {
			writes << elapsed
			lookups << load
		}
	}
	return {
		'profileWrite': provider_timings(writes)
		'profileHistory': provider_timings(lookups)
	}
}
