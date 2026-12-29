module chord

import hashish.internal.model
import json2
import os
import time

struct MergeCase {
	before []int
	after  []int
	ops    [][]int
}

struct MergeReplay {
	revision string
	tests    []string
	pool     []json2.Any
	steps    []MergeCase
}

fn test_merge_walk_against_pinned_chord() ! {
	ref := json2.decode[MergeReplay]($embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-ordered.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.tests.len == 7 && ref.steps.len == 212
	spec := RowOrder{key: ['id'], order: ['hidden', 'name']}
	mut operations := 0
	mut repeated := 0
	for step in ref.steps {
		before := step.before.map(ref.pool[it])
		after := step.after.map(ref.pool[it])
		if _ := spec.sorted(after) {
			// Repeated keys are valid in the low-level Pi splice test only.
		} else {
			repeated++
		}
		actual := spec.sorted_splices(before, after)!
		assert same_row_data(json2.Any(actual.rows), json2.Any(after))
		assert actual.ops.len == step.ops.len
		for i, raw in actual.ops {
			op := raw.as_array()
			expect := step.ops[i]
			assert op.len == 5 && op[0].str() == 'p'
			assert op[1] is []json2.Any && op[1].as_array().len == 0
			assert op[2].int() == expect[0] && op[3].int() == expect[1]
			assert same_row_data(op[4], json2.Any(expect[2..].map(ref.pool[it])))
			operations++
		}
		applied := apply_delta(json2.Any(before), actual.ops)!
		assert same_row_data(applied, json2.Any(after))
		assert same_row_data(json2.Any(before), json2.Any(step.before.map(ref.pool[it])))
	}
	assert repeated == 54
	eprintln('Matched all ${operations} splices and reconstructed 212 snapshots from seven Pi cases.')
}

fn test_ordering_and_key_identity() ! {
	spec := RowOrder{key:['tenant', 'id'], order:['visible', 'cost', 'name'], descending: true}
	rows := model.parse_json('[{"id":"a","tenant":"b:c","cost":1.25,"visible":true,"name":"z"},
		{"id":"a:b","tenant":"c","cost":10,"visible":false,"name":"z"},
		{"id":"a","tenant":"a","cost":1.25,"visible":true,"name":"𐀀"},
		{"id":"b","tenant":"a","cost":1.25,"visible":true,"name":""},
		{"id":"c","tenant":"a","cost":2,"visible":true,"name":"z"},
		{"id":"b:c","tenant":"a","cost":1.25,"visible":true,"name":"z"}]')!.as_array()
	result := spec.sorted(rows)!
	assert result == [rows[4], rows[3], rows[2], rows[0], rows[5], rows[1]]
	assert spec.sorted_splices(result, result)!.ops.len == 0
	if _ := spec.sorted_splices(rows, result) { assert false }
	simple := RowOrder{key:['id']}
	first := model.parse_json('[{"id":0,"display":{"a":null,"b":[true,1]}}]')!.as_array()
	next := model.parse_json('[{"display":{"b":[true,1.0],"a":null},"id":-0.0}]')!.as_array()
	ch := simple.sorted_splices(first, next)!
	assert ch.ops.len == 0
	assert model.encode(json2.Any(ch.rows)) == model.encode(json2.Any(first))
	changed := model.parse_json('[{"id":0,"display":{"a":null,"b":[true,"1"]}}]')!.as_array()
	assert simple.sorted_splices(first,changed)!.ops.len == 1
	for raw in ['[null]', '[1]', '[{}]', '[{"id":[]}]', '[{"id":null}]',
		'[{"id":"a"},{"id":"a"}]', '[{"id":1},{"id":"a"}]', '[{"id":0},{"id":-0.0}]'] {
		if _ := simple.sorted(model.parse_json(raw)!.as_array()) { assert false, raw }
	}
	for invalid in [RowOrder{}, RowOrder{key:['id','id']}, RowOrder{key:['id'], order:['id','id']}] {
		if _ := invalid.sorted(first) { assert false }
	}
	if _ := simple.sorted_splices(first, [rows[0]]) { assert false }
}

fn ordered_bench_rows(count int, every int) []json2.Any {
	mut rows := []json2.Any{cap: count}
	for i in 0 .. count {
		rows << json2.Any({'id': json2.Any(i), 'active': json2.Any(every > 0 && i % every == 0)})
	}
	return rows
}

fn test_oversized_ordered_update_replaces_the_root() ! {
	spec := RowOrder{key:['id']}
	first := ordered_bench_rows(1030, 0)
	second := ordered_bench_rows(1030, 2)
	change := spec.sorted_splices(first, second)!
	assert change.ops.len == 515
	send, ops := ordered_update(change, false, false, false, first.len)
	assert send && ops.len == 1 && ops[0].as_array()[0].str() == 'r'
	assert apply_delta(json2.Any(first), ops)! == json2.Any(second)
	failed, empty := ordered_update(change, true, false, false, first.len)
	assert failed && empty.len == 0
}

fn test_ordered_sparse_change() ! {
	spec := RowOrder{key:['id']}
	first := ordered_bench_rows(1000, 0)
	second := ordered_bench_rows(1000, 100)
	rounds := if os.getenv('HASHISH_TEST_ORDERED_BENCH') == '1' { 33 } else { 1 }
	mut ns := []i64{}
	mut size := 0
	for round in 0 .. rounds {
		timer := time.new_stopwatch()
		changes := spec.sorted_splices(first, second)!
		send, ops := ordered_update(changes, false, false, false, first.len)
		elapsed := timer.elapsed().nanoseconds()
		assert send && ops.len == 10
		if round >= 3 { ns << elapsed }
		if round == 0 {
			assert apply_delta(json2.Any(first), ops)! == json2.Any(second)
			size = model.encode(json2.Any(ops)).len
		}
	}
	base := model.encode(json2.Any([json2.Any([json2.Any('r'), json2.Any(second)])])).len
	assert size < base
	if ns.len > 0 {
		println(model.encode(json2.Any({'splices': json2.Any(size), 'replacement': json2.Any(base),
			'ns': json2.Any(ns.map(json2.Any(it)))})))
	}
}
