module main

import hashish
import os
import rand

fn receipt(_ int, seq i64) {
	println('Committed change ${seq}')
}

fn phase(store hashish.VroomSqlite) !string {
	task := store.exchange('{"op":"task","id":2}')!
	state := task.as_map()['state'] or { return error('Missing task') }
	status := state.as_map()['status'] or { return error('Missing status') }
	return status.str()
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-sqlite-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	writer := hashish.open_vroom_sqlite(root, 'products.sqlite', 'create', 'billing_')!
	defer { writer.close() }
	writer.commit('{"expectedSequence":0,"batches":[[
		{"type":"conversation","value":{"id":1}},
		{"type":"task","value":{"id":2,"conversationId":1,"kind":"review","version":1,
			"input":null,"background":false,"abortRequested":false,"state":{"status":"pending","checkpoint":0}}}
	]]}', receipt)!
	reader := hashish.open_vroom_sqlite(root, 'products.sqlite', 'read', 'billing_')!
	defer { reader.close() }
	update := '{"expectedSequence":1,"batches":[[
		{"type":"task","value":{"id":2,"conversationId":1,"kind":"review","version":1,
			"input":null,"background":false,"abortRequested":false,"state":{"status":"running","checkpoint":1}}}
	]]}'
	writer.commit(update, receipt)!
	if _ := writer.commit(update, receipt) {
		panic('Unexpected duplicate commit')
	}
	println('Stale retry rejected')
	println('Reader before refresh sees ' + phase(reader)!)
	reader.refresh()!
	println('Reader after refresh sees ' + phase(reader)!)
	reader.close()
	writer.close()
	resumed := hashish.open_vroom_sqlite(root, 'products.sqlite', 'write', 'billing_')!
	defer { resumed.close() }
	id := resumed.mint_id()!
	println('Next ID after reopening is ${id}')
}
