module main

import hashish
import os
import rand

fn receipt(_ int, seq i64) {
	println('Confirmed change ${seq}')
}

fn phase(store hashish.VroomJournal, at string) !string {
	doc := store.exchange('{"op":"document","id":3,"at":${at}}')!
	value := doc.as_map()['value'] or { return error('Missing document') }
	result := value.as_map()['phase'] or { return error('Missing phase') }
	return result.str()
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	writer := hashish.open_vroom_journal(root, 'billing', 'create')!
	defer { writer.close() }
	writer.commit('{"expectedSequence":0,"batches":[[
		{"type":"conversation","value":{"id":1}},
		{"type":"document.create","record":{"id":3,"kind":"release",
			"scope":{"kind":"conversation","conversationId":1},"history":"rewindable","fork":"asOf"},
			"content":{"kind":"base","version":1,"value":{"phase":"Review"}}}
	]]}', receipt)!
	reader := hashish.open_vroom_journal(root, 'billing', 'read')!
	defer { reader.close() }
	writer.commit('{"expectedSequence":1,"batches":[[
		{"type":"document.change","id":3,"content":{"kind":"delta","version":1,
			"ops":[["s",["phase"],"Hold"]]}}
	]]}', receipt)!
	println('Writer sees ' + phase(writer, '"current"')!)
	println('Reader before refresh sees ' + phase(reader, '"current"')!)
	reader.refresh()!
	println('Reader after refresh sees ' + phase(reader, '"current"')!)
	reader.close()
	writer.close()
	reopened := hashish.open_vroom_journal(root, 'billing', 'read')!
	defer { reopened.close() }
	println('Reopened history at change 1 shows ' + phase(reopened, '1')!)
	println('Reopened current decision is ' + phase(reopened, '"current"')!)
}
