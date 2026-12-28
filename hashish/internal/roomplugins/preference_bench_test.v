module roomplugins

import hashish.internal.model { field, sha, str_field, string_list, strings_any }
import json2
import os
import rand
import time

fn preference_times(ns []i64) json2.Any {
	assert ns.len == 100 && ns.all(it > 0)
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'p50Ns': json2.Any(sorted[49])
		'p95Ns': json2.Any(sorted[94])
		'p99Ns': json2.Any(sorted[98])
		'ns':    json2.Any(ns.map(json2.Any(it)))
	}
}

fn check_preference_sample(report json2.Any, status string, revision int, on bool, also []string) {
	row := report.as_map()
	assert str_field(row, 'status') == status
	assert field(row, 'revision').int() == revision
	assert field(row, 'applied').bool() == (status == 'saved')
	assert string_list(row, 'also') == also
	states := field(row, 'states').as_array()
	assert states.len == 3
	for i, state in states {
		entry := state.as_map()
		assert str_field(entry, 'name') == preference_names[i]
		assert str_field(entry, 'source') == 'app'
		assert field(entry, 'available').bool()
		assert field(entry, 'on').bool() == (on || preference_names[i] == 'pi.markdown-documents')
	}
}

// Use real SQLite API calls on a single pre-seeded private database.
// Include open, validation and close in each timer, and commit for saves.
// Keep setup, result checks and JSON output outside the timed regions.
fn test_private_preference_benchmark() ! {
	if os.getenv('HASHISH_PREFERENCES_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'hashish-preferences-bench-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or { panic(err) } }
	user := sha('synthetic preference benchmark')
	product := 'sample'
	skills := {
		'vroom.read':    'read'
		'vroom.context': 'context'
		'vroom.write':   'write'
	}
	group := ['pi.search', 'pi.context']
	store := Settings{}
	initial := store.change_preferences(root, product, user, skills, 0, preference_names, true, true)!
	check_preference_sample(initial, 'saved', 1, true, [])
	samples, warmup := 100, 10
	mut inventory := []i64{cap: samples}
	mut proposal := []i64{cap: samples}
	mut save := []i64{cap: samples}
	mut feature := []i64{cap: samples}
	for i in 0 .. warmup + samples {
		revision := i + 1
		on := i % 2 != 0
		request := if on { ['pi.context'] } else { ['pi.search'] }
		companion := if on { ['pi.search'] } else { ['pi.context'] }

		mut timer := time.new_stopwatch()
		current := store.snapshot().preference_inventory(root, product, user, skills)!
		inventory_ns := timer.elapsed().nanoseconds()

		timer.restart()
		proposed := store.change_preferences(root, product, user, skills, revision, request, on, false)!
		proposal_ns := timer.elapsed().nanoseconds()

		timer.restart()
		saved := store.change_preferences(root, product, user, skills, revision, group, on, true)!
		save_ns := timer.elapsed().nanoseconds()

		timer.restart()
		enabled := store.snapshot().feature_enabled(root, product, user, 'pi.context', true)!
		feature_ns := timer.elapsed().nanoseconds()

		check_preference_sample(current, 'inventory', revision, !on, [])
		check_preference_sample(proposed, 'needsCompanions', revision, !on, companion)
		check_preference_sample(saved, 'saved', revision + 1, on, [])
		assert enabled == on
		if i < warmup { continue }
		inventory << inventory_ns
		proposal << proposal_ns
		save << save_ns
		feature << feature_ns
	}
	settings := {
		'platform':    json2.Any(@OS)
		'arch':        json2.Any(@PLATFORM)
		'interleaved': json2.Any(true)
		'features':    json2.Any(preference_names.len)
		'storage':     json2.Any('SQLite')
		'synchronous': json2.Any('FULL')
		'group':       json2.Any(strings_any(group))
		'proposal':    json2.Any('alternate disabling search and enabling context')
		'feature':     json2.Any('pi.context')
	}
	println(json2.encode({
		'warmup':    json2.Any(warmup)
		'samples':   json2.Any(samples)
		'settings':  json2.Any(settings)
		'inventory': preference_times(inventory)
		'proposal':  preference_times(proposal)
		'save':      preference_times(save)
		'feature':   preference_times(feature)
	}))
}
