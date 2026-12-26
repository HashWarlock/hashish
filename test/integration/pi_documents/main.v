module main

// Optional cross-runtime test driver. Only the pinned synthetic changes
// may be applied. The caller supplies a private disposable directory.
import hashish
import json2
import os

fn main() {
	if os.args.len != 5 { panic('Expected root, file, action, index') }
	root, file, action := os.args[1], os.args[2], os.args[3]
	i := os.args[4].int()
	suite := json2.decode[json2.Any]($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-persistence.json').to_string())!.as_map()
	mode := if action == 'commit' {
		if i == 0 { 'create' } else { 'write' }
	} else {
		'read'
	}
	store := hashish.open_vroom_pi_documents(root, file, mode, suite['owner']!.str(),
		hashish.compact(suite['declarations']!), suite['checkpoint']!.int())!
	defer { store.close() }
	if action == 'commit' {
		seq := store.commit(i, hashish.compact(suite['batches']!.as_array()[i]))!
		if seq != i + 1 { panic('Unexpected commit sequence') }
		return
	}
	if action != 'read' || store.sequence()! != i { panic('Unexpected sequence') }
	expected := suite['frames']!.as_array()[i].as_map()
	name := 'notes.note'
	keys := store.keys(name, none, 256)!
	if keys != expected['keys']!.as_array().map(it.str()) { panic('Unexpected key order') }
	for index, key in keys {
		got := store.get(name, key)!.as_map()
		want := expected['rows']!.as_array()[index].as_map()
		for prop in ['stored', 'value'] {
			fields := want[prop]!.as_map()
			data := got[prop]!.as_map()
			if data.len != fields.len { panic('Unexpected fields') }
			for k, v in fields {
				if hashish.compact(data[k]!) != hashish.compact(v) {
					panic('Mismatch in ${prop}.${k}')
				}
			}
		}
	}
}
