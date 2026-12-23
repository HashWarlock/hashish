module durable

import json2
import math
import hashish.internal.model { encode }
import os
import time

struct UsageReference {
	revision string
	samples  []Usage
	pairs    []UsagePair
	groups   []UsageGroup
}

struct UsagePair {
	left     int
	right    int
	expected Usage
}

struct UsageGroup {
	name    string
	records []UsageRecord
	state   UsageState
	sum     UsageState
}

struct UsageRecord {
	bucket UsageBucket
	name   string
	sample int
	after  Usage
}

fn test_usage_state_replays_pinned_conversation_ledgers() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-usage.json').to_string()
	pi := json2.decode[UsageReference](raw, strict: true)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.samples.len == 8 && pi.pairs.len == 64 && pi.groups.len == 13
	assert pi.samples[0].reasoning == none
	assert pi.samples[2].reasoning != none
	for i, pair in pi.pairs {
		row := add_usage(pi.samples[pair.left], pi.samples[pair.right])!
		assert row == pair.expected, 'Add usage ${i}'
	}
	mut total := UsageState{}
	mut recorded := 0
	for group in pi.groups {
		mut state := UsageState{}
		for i, item in group.records {
			state.record(item.bucket, item.name, pi.samples[item.sample])!
			after := if item.bucket == .models {
				state.models[item.name]
			} else {
				state.tools[item.name]
			}
			assert after == item.after, '${group.name} record ${i}'
			recorded++
		}
		assert state == group.state, group.name
		total.merge(state)!
		assert state == group.state, group.name
		assert total == group.sum, group.name
	}
	assert recorded == 83
	for name in ['__proto__', 'constructor', 'toString'] {
		assert name in total.tools
	}
}

fn test_usage_preserves_optional_zeroes_and_independent_totals() ! {
	no_details := Usage{ input: 1, output: 2, total_tokens: 10, cost: UsageCost{ total: 0.25 } }
	zeroes := Usage{ reasoning: 0, image_output: 0, cache_write_1h: 0, cost: UsageCost{ total_from_provider: true } }
	plain := add_usage(no_details, no_details)!
	assert plain.reasoning == none && plain.image_output == none && plain.cache_write_1h == none
	assert plain.total_tokens == 20 && plain.cost.total == 0.5
	value := add_usage(no_details, zeroes)!
	assert value.reasoning != none && value.image_output != none && value.cache_write_1h != none
	assert value.cost.total_from_provider == none
	reverse := add_usage(zeroes, no_details)!
	assert reverse.cost.total_from_provider or { false }
}

fn test_usage_rejects_bad_inputs_without_mutation() ! {
	maximum := Usage{
		input:          max_i64
		output:         max_i64
		cache_read:     max_i64
		cache_write:    max_i64
		cache_write_1h: max_i64
		reasoning:      max_i64
		image_output:   max_i64
		total_tokens:   max_i64
	}
	for delta in [Usage{ input: 1 }, Usage{ output: 1 }, Usage{ cache_read: 1 },
		Usage{ cache_write: 1 }, Usage{ cache_write_1h: 1 }, Usage{ reasoning: 1 },
		Usage{ image_output: 1 }, Usage{ total_tokens: 1 }] {
		if _ := add_usage(maximum, delta) {
			assert false
		}
	}
	assert add_usage(maximum, Usage{})! == maximum
	mut state := UsageState{}
	for bad in [Usage{ input: -1 }, Usage{ output: -1 }, Usage{ cache_read: -1 },
		Usage{ cache_write: -1 }, Usage{ cache_write_1h: -1 }, Usage{ reasoning: -1 },
		Usage{ image_output: -1 }, Usage{ total_tokens: -1 },
		Usage{ cost: UsageCost{ input: math.nan() } },
		Usage{ cost: UsageCost{ cache_read: math.inf(1) } },
		Usage{ cost: UsageCost{ cache_write: -1 } }, Usage{ cost: UsageCost{ output: -0.5 } },
		Usage{ cost: UsageCost{ total: math.inf(-1) } }] {
		state.record(.tools, 'lookup', bad) or {
			assert state.tools.len == 0
			continue
		}
		assert false
	}
	big := Usage{ cost: UsageCost{ total: 1e308 } }
	state.record(.tools, 'lookup', big)!
	state.record(.tools, 'lookup', big) or {
		assert state.tools['lookup'] == big
		return
	}
	assert false
}

fn test_usage_merge_fails_atomically_and_owns_new_entries() ! {
	mut target := UsageState{}
	target.record(.models, 'local/m', Usage{ input: 3 })!
	target.record(.tools, 'x', Usage{ input: max_i64 })!
	mut delta := UsageState{}
	delta.record(.models, 'local/m', Usage{ input: 2 })!
	delta.record(.tools, 'y', Usage{ input: 1 })!
	delta.record(.tools, 'x', Usage{ input: 1 })!
	mut failed := false
	target.merge(delta) or { failed = true }
	assert failed && target.models['local/m'].input == 3 && 'y' !in target.tools
	assert target.tools['x'].input == max_i64
	mut fresh := UsageState{}
	fresh.merge(delta)!
	delta.tools.clear()
	assert fresh.tools.len == 2
	fresh.merge(fresh)!
	assert fresh.models['local/m'].input == 4 && fresh.tools['x'].input == 2
}

fn test_usage_names_cover_durable_provider_and_model_bounds() ! {
	mut state := UsageState{}
	state.record(.models, 'a'.repeat(64) + '/' + 'M'.repeat(128), Usage{})!
	state.record(.models, 'm.local/A/b:c@d_9', Usage{})!
	state.record(.tools, 'X'.repeat(128), Usage{})!
	for bad in ['', '/', 'model', 'A/b', 'x/', 'x//', 'x/@id', 'x/tool name', 'x/a\n',
		'x/' + 'b'.repeat(129), 'x'.repeat(65) + '/b'] {
		state.record(.models, bad, Usage{}) or { continue }
		assert false
	}
	for bad in ['', 'a b', 'x\n', 'b'.repeat(129), [u8(0xff)].bytestr()] {
		state.record(.tools, bad, Usage{}) or { continue }
		assert false
	}
	assert state.models.len == 2 && state.tools.len == 1
}

fn test_usage_model_merge_checks_external_rows_and_initial_cost_marker() ! {
	mut state := UsageState{}
	estimate := Usage{ input: 1, cost: UsageCost{ total_from_provider: false, total: 1.0 } }
	bill := Usage{ input: 2, cost: UsageCost{ total_from_provider: true, total: 0.5 } }
	state.record(.models, 'demo/test', estimate)!
	state.record(.models, 'demo/test', bill)!
	value := state.models['demo/test']
	assert value.cost.total_from_provider != none
	assert !(value.cost.total_from_provider or { true })
	assert value.cost.total == 1.5 && value.input == 3
	for bad in [UsageState{
		models: {
			'invalid': bill
		}
	}, UsageState{
		tools: {
			'test': Usage{ cache_write_1h: -1 }
		}
	}] {
		state.merge(bad) or {
			assert state.models.len == 1 && state.tools.len == 0
			assert state.models['demo/test'] == value
			continue
		}
		assert false
	}
}

// Fresh room-size batches, with one new and one repeated sample per model.
// Exclude input construction, verification, storage and the stats endpoint.
fn test_usage_record_benchmark() ! {
	if os.getenv('HASHISH_USAGE_BENCH') != '1' { return }
	mut labels := []string{}
	for i in 0 .. 256 { labels << 'model.local/model-' + i.str() }
	row := Usage{
		input:          100
		output:         25
		cache_read:     32
		cache_write:    8
		cache_write_1h: 4
		reasoning:      7
		image_output:   2
		total_tokens:   165
		cost:           UsageCost{ input: 0.125, output: 0.25, total: 0.375 }
	}
	expected := add_usage(row, row)!
	mut ns := []i64{cap: 100}
	for round in 0 .. 110 {
		mut state := UsageState{}
		timer := time.new_stopwatch()
		for _ in 0 .. 2 {
			for name in labels { state.record(.models, name, row)! }
		}
		elapsed := timer.elapsed().nanoseconds()
		assert state.models.len == labels.len
		for name in labels {
			assert state.models[name] == expected
		}
		if round >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'models':  json2.Any(labels.len)
		'records': labels.len * 2
		'warmup':  10
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
	})))
}
