module durable

import hashish.internal.model { field, parse_json, str_field }
import json2
import os
import time

struct MemorySchedule {
	order    []int
	observed []int
}

struct MemoryObservation {
	start  u64
	finish u64
	value  int
}

// Every operation must fit inside its call window in the proposed order.
// If an earlier start is later than this finish, that order is impossible.
fn fits_memory_history(calls []MemoryObservation, schedules []MemorySchedule) bool {
	if calls.len != 5 { return false }
	for schedule in schedules {
		mut valid := true
		mut latest_start := u64(0)
		for index in schedule.order {
			call := calls[index]
			if call.start > latest_start { latest_start = call.start }
			if call.value != schedule.observed[index] || call.finish < latest_start {
				valid = false
				break
			}
		}
		if valid { return true }
	}
	return false
}

fn memory_read_during_apply(calls []MemoryObservation) bool {
	for write in calls[..2] {
		for read in calls[2..4] {
			if read.start < write.finish && write.start < read.finish { return true }
		}
	}
	return false
}

fn memory_page_request() map[string]json2.Any {
	return {
		'op':    json2.Any('scanEntries')
		'query': json2.Any({
			'conversationId': json2.Any(1)
			'order':          'ascending'
		})
		'limit': json2.Any(4)
	}
}

fn observe_memory_call(store SharedMemory, plan MemoryPlan, index int, expected []json2.Any,
	ready chan bool, start chan bool) MemoryObservation {
	request := memory_page_request()
	ready <- true
	_ := <-start
	begin := time.sys_mono_now()
	if index < 2 {
		seq := plan.apply() or { return MemoryObservation{ value: -1 } }
		return MemoryObservation{begin, time.sys_mono_now(), int(seq)}
	}
	if index == 4 {
		id := store.mint_id() or { return MemoryObservation{ value: -1 } }
		return MemoryObservation{begin, time.sys_mono_now(), int(id)}
	}
	page := store.query(request) or { return MemoryObservation{ value: -1 } }
	end := time.sys_mono_now()
	body := page.as_map()
	rows := field(body, 'items').as_array()
	if body.len != 1 || field(body, 'items') !is []json2.Any || (rows.len != 0 && rows != expected) {
		return MemoryObservation{ value: -1 }
	}
	return MemoryObservation{begin, end, rows.len}
}

fn shared_memory_root() ![]json2.Any {
	return parse_json('[{"type":"conversation","value":{"id":1}}]')!.as_array()
}

fn test_memory_histories_respect_real_time_and_reject_partial_reads() {
	schedules := [MemorySchedule{[0, 1, 2, 3, 4], [7, 7, 2, 2, 10]}]
	mut calls := []MemoryObservation{len: 5, init: MemoryObservation{1, 6, schedules[0].observed[index]}}
	assert fits_memory_history(calls, schedules)
	calls[2] = MemoryObservation{1, 2, 1}
	assert !fits_memory_history(calls, schedules)
	calls[2] = MemoryObservation{1, 2, 2}
	calls[0] = MemoryObservation{4, 5, 7}
	assert !fits_memory_history(calls, schedules)
}

fn test_shared_memory_matches_pi_serial_histories() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-memory-race.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	writes := field(fixture, 'writes').as_array()
	expected := writes.map(field(it.as_map(), 'value'))
	root := shared_memory_root()!
	mut schedules := []MemorySchedule{}
	for row in field(fixture, 'schedules').as_array() {
		order := field(row.as_map(), 'order').as_array().map(it.int())
		values := field(row.as_map(), 'observed').as_array().map(it.int())
		assert order.sorted() == [0, 1, 2, 3, 4] && values.len == 5
		schedules << MemorySchedule{order, values}
	}
	assert schedules.len == 120
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	mut overlapping := 0
	for round in 0 .. (if measuring { 110 } else { 12 }) {
		store := new_shared_memory()
		init := store.commit([root], ignore_memory_receipt)!
		if init.refused { return error('Missing root') }
		plan := store.prepare_commit(writes, i64(7))!
		ready := chan bool{cap: 5}
		start := chan bool{cap: 5}
		mut jobs := []thread MemoryObservation{}
		for i in 0 .. 5 {
			jobs << spawn observe_memory_call(store, plan, i, expected, ready, start)
		}
		for _ in 0 .. 5 { _ := <-ready }
		timer := time.new_stopwatch()
		for _ in 0 .. 5 { start <- true }
		calls := jobs.wait()
		elapsed := timer.elapsed().nanoseconds()
		if !fits_memory_history(calls, schedules) {
			return error('No legal Pi order for round ${round} with ${calls}')
		}
		last := store.query({
			'op': json2.Any('entry')
			'id': 9
		})!
		receipt := plan.apply()!
		next := store.mint_id()!
		store.close()
		if field(last.as_map(), 'commitSeq').int() != 7 || receipt != 7
			|| next != (if calls[4].value == 2 { 10 } else { 11 }) {
			return error('Invalid final revision or ID reservation')
		}
		if round >= 10 {
			samples << elapsed
			if memory_read_during_apply(calls) { overlapping++ }
		}
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'workers':     json2.Any(5)
		'overlapping': overlapping
		'orders':      schedules.len
		'warmup':      10
		'samples':     samples.len
		'p50Ns':       sorted[49]
		'p95Ns':       sorted[94]
		'p99Ns':       sorted[98]
		'ns':          json2.Any(samples.map(json2.Any(it)))
	}))
}

fn attempt_memory_plan(plan MemoryPlan) i64 {
	return plan.apply() or { i64(-1) }
}

fn test_competing_memory_plans_keep_independent_writes_and_one_winner() ! {
	for seq in [i64(7), 9] {
		store := new_shared_memory()
		alias := store
		store.commit([shared_memory_root()!], ignore_memory_receipt)!
		one := parse_json('[{"type":"entry","value":{"id":2,"conversationId":1,"data":"one"}}]')!.as_array()
		two := parse_json('[{"type":"entry","value":{"id":3,"conversationId":1,"data":"two"}}]')!.as_array()
		left := store.prepare_commit(one, i64(7))!
		right := alias.prepare_commit(two, seq)!
		mut input := one[0].as_map()['value']!.as_map()
		input['data'] = 'different'
		mut preview := right.preview.writes[0].as_map()['value']!.as_map()
		preview['data'] = 'different'
		a := spawn attempt_memory_plan(left)
		b := spawn attempt_memory_plan(right)
		x := a.wait()
		y := b.wait()
		assert (x == 7 && y == -1) || (x == -1 && y == seq)
		winner := if x == 7 { left } else { right }
		loser := if x == 7 { right } else { left }
		page := store.query(memory_page_request())!.as_map()
		items := field(page, 'items').as_array()
		assert items.len == 1
		assert str_field(items[0].as_map(), 'data') == (if x == 7 { 'one' } else { 'two' })
		advance := alias.commit([[]json2.Any{}], ignore_memory_receipt)!
		assert advance.receipts == [winner.preview.seq + 1]
		repeat := winner.apply()!
		assert repeat == winner.preview.seq
		if _ := loser.apply() {
			assert false
		}
		pending := store.prepare_commit([]json2.Any{}, none)!
		alias.close()
		store.close()
		assert store.is_closed()
		if _ := pending.apply() {
			assert false
		}
		if _ := winner.apply() {
			assert false
		}
		if _ := alias.mint_id() {
			assert false
		}
		if _ := store.query(memory_page_request()) {
			assert false
		}
		if _ := alias.prepare_commit(one, none) {
			assert false
		}
		if _ := store.commit([two], ignore_memory_receipt) {
			assert false
		}
	}
}

struct ReceiptLog {
mut:
	seqs []i64
}

fn test_shared_memory_reentrant_receipts_see_only_the_accepted_prefix() ! {
	store := new_shared_memory()
	defer { store.close() }
	root := shared_memory_root()!
	one := parse_json('[{"type":"entry","value":{"id":8,"conversationId":1}}]')!.as_array()
	bad := parse_json('[{"type":"entry","value":{"id":9,"conversationId":1}},{"type":"entry","value":{"id":8,"conversationId":1}}]')!.as_array()
	last := parse_json('[{"type":"entry","value":{"id":10,"conversationId":1}}]')!.as_array()
	mut received := &ReceiptLog{}
	receive := fn [store, mut received] (index int, seq i64) {
		page := store.query(memory_page_request()) or { panic(err) }
		rows := field(page.as_map(), 'items').as_array()
		assert rows.len == 1 && field(rows[0].as_map(), 'id').int() == 8
		assert index == received.seqs.len
		received.seqs << seq
	}
	result := store.commit([root, one, bad, last], receive)!
	assert result.refused
	assert received.seqs == [i64(1), 2] && received.seqs == result.receipts
	next := store.mint_id()!
	assert next == 9
}

fn reserve_memory_id(store SharedMemory) i64 {
	return store.mint_id() or { i64(-1) }
}

fn test_shared_memory_reserves_each_id_once_per_owner() ! {
	store := new_shared_memory()
	defer { store.close() }
	mut callers := []thread i64{}
	for _ in 0 .. 24 { callers << spawn reserve_memory_id(store) }
	mut allocated := callers.wait()
	allocated.sort()
	assert allocated == []i64{len: 24, init: i64(index + 2)}
	independent := new_shared_memory()
	defer { independent.close() }
	first := independent.mint_id()!
	assert first == 2
}
