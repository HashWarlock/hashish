module main

import hashish
import os
import rand

fn received(_ int, seq i64) {
	println('Committed change ${seq}')
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-chord-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	source := hashish.open_vroom_chord(root, 'billing', 'create', 'product')!
	defer { source.close() }
	// Commit 1 declares the product tables. Keep a historical release
	// decision available after its retirement from the current view.
	result := source.commit('{"expectedSequence":1,"batches":[
		[{"type":"conversation","value":{"id":1}}],
		[{"type":"document.create","record":{"id":2,"kind":"release",
			"scope":{"kind":"conversation","conversationId":1},"history":"rewindable","fork":"asOf"},
			"content":{"kind":"base","version":1,"value":{"decision":"approved"}}}],
		[{"type":"document.retire","id":2}]
	]}', received)!
	if result.refused { panic('Could not store the decision') }
	replica := hashish.open_vroom_chord(root, 'review', 'replica', 'product')!
	defer { replica.close() }
	seq := replica.apply_commits(0, source.outbox(0, 64)!.as_array())!
	println('Replayed ${seq} commits')
	replica.close()
	reader := hashish.open_vroom_chord(root, 'review', 'read', 'product')!
	defer { reader.close() }
	if hashish.compact(reader.export_archive()!) != hashish.compact(source.export_archive()!) {
		panic('Archive mismatch')
	}
	println('Archives match after reopening')
	doc := reader.exchange('{"op":"document","id":2,"at":3}')!
	value := doc.as_map()['value']!
	println('Decision at change 3 is ' + value.as_map()['decision']!.str())
	current := reader.exchange('{"op":"document","id":2,"at":"current"}')!
	if hashish.compact(current) != 'null' { panic('Expected retirement') }
	println('The decision has been retired')
	parts := reader.export_archive()!.as_array()
	resumed := hashish.import_vroom_chord(root, 'handoff', 'product', parts)!
	defer { resumed.close() }
	id := resumed.mint_id()!
	turn := resumed.commit('{"expectedSequence":${seq},"batches":[[{"type":"entry",
		"value":{"id":${id},"conversationId":1,"kind":"pi.user","model":[
		{"role":"user","content":"Review the next release","timestamp":1}]}}]]}', received)!
	if turn.refused || resumed.outbox(seq, 1)!.as_array().len != 1
		|| hashish.compact(resumed.exchange('{"op":"document","id":2,"at":3}')!) != hashish.compact(doc) {
		panic('Could not resume the archive')
	}
	println('Resumed with entry ${id} and preserved the earlier decision')
}
