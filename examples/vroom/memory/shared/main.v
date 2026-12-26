module main

import hashish
import json2

// Two callers may retry the same plan. Only one copy reaches the store.
fn main() {
	store := hashish.new_vroom_memory()
	defer { store.close() }
	writes := json2.decode[[]json2.Any]('[{"type":"conversation","value":{"id":1}}]')!
	plan := store.prepare_commit(writes, none)!
	other := store.prepare_commit(writes, i64(9))!
	first := spawn plan.apply()
	second := spawn plan.apply()
	left := first.wait()!
	right := second.wait()!
	println('Receipts ${left} and ${right}')
	if _ := other.apply() {
		panic('Accepted a stale preparation')
	}
	println('Stale preparation rejected')
	page := store.query({
		'op':    json2.Any('scanConversations')
		'query': json2.Any(map[string]json2.Any{})
		'limit': 4
	})!
	println('Conversations ${hashish.compact(page)}')
}
