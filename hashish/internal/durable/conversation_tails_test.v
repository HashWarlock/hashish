module durable

import hashish.internal.model { encode, field }
import json2
import os
import time

struct TailFixture {
	revision string
	series   []TailTrace
}

struct TailTrace {
	name  string
	steps []TailStep
}

struct TailStep {
	action      string
	id          i64
	cutoff      ?i64
	writes      []TailFixtureWrite
	read_id     i64
	read_marker TailEntry
	fail        bool
	reads       int
	failed      bool
	result      i64
	found       TailEntry
	markers     int
	size        int
	first       int
	count       int
	plain       bool
}

struct TailFixtureWrite {
	kind   string
	id     i64
	parent ?TailParent
	entry  TailEntry
}

fn tail_fill(mut tails ConversationTails, first int, count int, plain bool) ! {
	for id in first .. first + count {
		mut batch := [TailWrite(TailEntry{ id: id * 2, conversation_id: id, kind: 'note' })]
		if !plain {
			batch << TailEntry{
				id:              id * 2 + 1
				conversation_id: id
				kind:            'summary'
				head:            id * 2
			}
		}
		tails.apply(batch)!
		assert tails.size() <= 4096 && tails.markers() <= 256
	}
}

fn test_conversation_tails_replay_pi() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-conversation-tails.json').to_string()
	fixture := json2.decode[TailFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.series.len == 6
	mut steps := 0
	mut batches := 0
	mut reads := 0
	for trace in fixture.series {
		mut tails := ConversationTails{}
		for i, step in trace.steps {
			mut read_count := [0]
			mut result := i64(0)
			mut found := TailEntry{}
			mut failed := false
			label := trace.name + ' step ' + i.str()
			match step.action {
				'apply' {
					mut batch := []TailWrite{}
					for w in step.writes {
						match w.kind {
							'conversation' {
								batch << TailConversation{ id: w.id, parent: w.parent }
							}
							'entry' { batch << w.entry }
							'unrelated' { batch << TailUnrelated{} }
							else { return error('Unknown write') }
						}
					}
					tails.apply(batch)!
					batches++
				}
				'fill' {
					tail_fill(mut tails, step.first, step.count, step.plain)!
					batches += step.count
				}
				'peek' { result = tails.peek(step.id) or { i64(-1) } }
				'latest' {
					result = tails.latest(step.id, fn [step, mut read_count] () !i64 {
						read_count[0]++
						if step.fail { return error('storage unavailable') }
						return step.read_id
					}) or {
						assert err.msg() == 'storage unavailable', label
						failed = true
						i64(0)
					}
				}
				'marker' {
					found = tails.marker(step.id, step.cutoff, fn [step, mut read_count] () !TailEntry {
						read_count[0]++
						if step.fail { return error('storage unavailable') }
						return step.read_marker
					}) or {
						assert err.msg() == 'storage unavailable', label
						failed = true
						TailEntry{}
					}
				}
				else { return error('Unknown action') }
			}
			assert step.failed == failed, label
			assert step.reads == read_count[0], label
			assert step.result == result, label
			assert step.found == found, label
			assert tails.size() == step.size && tails.markers() == step.markers, label
			steps++
			reads += read_count[0]
		}
	}
	assert steps == 90 && reads == 26 && batches == 9108
}

fn unexpected_tail_read() !TailEntry {
	return error('Unexpected marker read')
}

fn unexpected_id_read() !i64 {
	return error('Unexpected latest read')
}

fn test_conversation_tails_reject_invalid_inputs_and_read_errors() ! {
	mut tails := ConversationTails{}
	for bad in [TailWrite(TailConversation{}), TailConversation{ id: 1, parent: TailParent{} },
		TailEntry{ id: -1, conversation_id: 1 }, TailEntry{ id: 5, head: 6, conversation_id: 1 }] {
		tails.apply([TailWrite(TailConversation{ id: 7 }), bad]) or {
			assert tails.peek(7) == none
			assert tails.size() == 0 && tails.markers() == 0
			continue
		}
		assert false
	}
	if _ := tails.latest(1, fn () !i64 { return -1 }) {
		assert false
	}
	for bad in [TailEntry{ id: 3, conversation_id: 1 },
		TailEntry{ id: 4, conversation_id: 1, head: 1 }, TailEntry{ id: 0, conversation_id: 1 }] {
		if _ := tails.marker(1, i64(3), fn [bad] () !TailEntry { return bad }) {
			assert false
		}
	}
	assert tails.size() == 0 && tails.markers() == 0
}

// Check mutation through both nested arrays and objects. Inserting a new
// field only at the top level would miss shallow-copy bugs.
fn test_conversation_tails_nested_snapshots() ! {
	for from_storage in [false, true] {
		mut tails := ConversationTails{}
		wide := i64(9007199254740993)
		source := TailEntry{
			id:              5
			conversation_id: 2
			kind:            'summary'
			head:            4
			fields:          {
				'data': json2.Any([json2.Any({
					'value': json2.Any(wide)
				})])
			}
		}
		if from_storage {
			tails.marker(2, none, fn [source] () !TailEntry { return source })!
		} else {
			tails.apply([TailWrite(source)])!
		}
		mut nested_source := source.fields['data']!.as_array()[0].as_map()
		nested_source['value'] = 'changed'
		assert source.fields['data']!.as_array()[0].as_map()['value']!.str() == 'changed'
		first := tails.marker(2, none, unexpected_tail_read)!
		assert first.fields['data']!.as_array()[0].as_map()['value']!.i64() == wide
		mut nested_first := first.fields['data']!.as_array()[0].as_map()
		nested_first['value'] = 'read changed'
		assert first.fields['data']!.as_array()[0].as_map()['value']!.str() == 'read changed'
		second := tails.marker(2, none, unexpected_tail_read)!
		assert second.fields['data']!.as_array()[0].as_map()['value']!.i64() == wide
	}
}

fn test_conversation_tails_benchmark() ! {
	if os.getenv('HASHISH_TAILS_BENCH') != '1' { return }
	mut tails := ConversationTails{}
	tail_fill(mut tails, 1, 4096, false)!
	mut ns := []i64{cap: 100}
	for round in 0 .. 110 {
		mut result := i64(0)
		timer := time.new_stopwatch()
		for i in 3841 .. 4097 {
			result += tails.latest(i, unexpected_id_read)!
			result += tails.marker(i, none, unexpected_tail_read)!.head
		}
		elapsed := timer.elapsed().nanoseconds()
		assert result == 2 * (3841 + 4096) * 256 + 256
		assert tails.size() == 4096 && tails.markers() == 256
		if round >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'session':    session_times_by_path()!
		'latestHits': json2.Any(256)
		'markerHits': 256
		'warmup':     10
		'samples':    ns.len
		'ns':         json2.Any(ns.map(json2.Any(it)))
		'p50Ns':      sorted[49]
		'p95Ns':      sorted[94]
		'p99Ns':      sorted[98]
	})))
}

// Exercise the links under mixed hits, non-touching misses, replacements
// and evictions. A short array is a deliberately different reference model.
fn test_tail_links_under_repeated_eviction() {
	for capacity in [1, 2, 7, 31] {
		mut index := TailLru[i64]{}
		mut order := []i64{}
		mut values := map[i64]i64{}
		mut seed := 71
		for i in 0 .. 4096 {
			seed = (seed * 547 + 17) % 65521
			id := i64(seed % (capacity * 2 + 1)) + 9007199254740993
			position := order.index(id)
			if i % 3 == 0 {
				if value := index.use(id) {
					assert position != -1 && value == values[id]
				} else {
					assert position == -1
					continue
				}
			} else {
				index.put(id, i64(i), capacity)
				values[id] = i
			}
			if position != -1 { order.delete(position) }
			order << id
			if order.len > capacity {
				values.delete(order[0])
				order.delete(0)
			}
			assert order.len == index.nodes.len
			assert index.oldest == order.first() && index.newest == order.last()
			for n, key in order {
				slot := index.nodes[key]
				assert slot.value == values[key]
				assert slot.older == if n == 0 { i64(0) } else { order[n - 1] }
				assert slot.newer == if n + 1 == order.len { i64(0) } else { order[n + 1] }
			}
		}
	}
}

fn session_times(values []i64) json2.Any {
	mut sorted := values.clone()
	sorted.sort()
	return {
		'warmup': json2.Any(10)
		'samples': values.len
		'ns': json2.Any(values.map(json2.Any(it)))
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
	}
}

// Read the same session through the writer and uncached reader paths.
// A second pair isolates the first bounds read after each append from
// the cost of creating the projection and deriving the range.
fn session_times_by_path() !json2.Any {
	mut memory := new_memory_store()
	defer { memory.close() }
	mut writes := [json2.Any({'type': json2.Any('conversation'), 'value': {'id': json2.Any(2)}})]
	for i in 3 .. 131 {
		mut row := {'id': json2.Any(i), 'conversationId': json2.Any(2), 'kind': json2.Any('note')}
		if i == 130 { row['head'] = 99 }
		writes << json2.Any({'type': json2.Any('entry'), 'value': row})
	}
	assert memory.commit([writes], ignore_memory_receipt)!.receipts == [i64(1)]
	lookup := {'op': json2.Any('contextBounds'), 'conversationId': json2.Any(2)}
	view := {'op': json2.Any('readContext'), 'conversationId': json2.Any(2)}
	mut cached := []i64{cap: 100}
	mut uncached := []i64{cap: 100}
	mut after := []i64{cap: 100}
	mut ranges := []i64{cap: 100}
	for i in 0 .. 110 {
		expected := memory.query(lookup)!
		timer := time.new_stopwatch()
		a := memory.query(lookup)!
		hit := timer.elapsed().nanoseconds()
		read := time.new_stopwatch()
		b := memory.session_query(lookup, false)!
		miss := read.elapsed().nanoseconds()
		assert a == expected && b == expected
		batch := [json2.Any({'type': json2.Any('entry'), 'value': {
			'id': json2.Any(131 + i), 'conversationId': 2, 'kind': 'note'
		}})]
		assert memory.commit([batch], ignore_memory_receipt)!.receipts == [i64(i + 2)]
		changed := time.new_stopwatch()
		result := memory.query(lookup)!
		refresh := changed.elapsed().nanoseconds()
		assert memory.view == none
		assert field(result.as_map(), 'tail').int() == 131 + i
		derive := time.new_stopwatch()
		context := memory.query(view)!
		complete := derive.elapsed().nanoseconds()
		assert field(context.as_map(), 'entries').as_array().len == 33 + i
		if i >= 10 {
			cached << hit
			uncached << miss
			after << refresh
			ranges << complete
		}
	}
	return {
		'cachedBounds': session_times(cached)
		'uncachedBounds': session_times(uncached)
		'afterAppend': session_times(after)
		'readContext': session_times(ranges)
	}
}
