module main

import hashish
import os
import rand

// Both records belong to the same release. Changing one without the other
// would tell reviewers the wrong story.
const definitions = '[
	{"name":"checks","version":1,"keyed":true,"persist":true,"initial":{"open":0},
	 "schema":{"type":"object","required":["open"],"additionalProperties":false,
	 "properties":{"open":{"type":"integer","minimum":0}}}},
	{"name":"release","version":1,"persist":true,"initial":{"decision":"Pending"},
	 "schema":{"type":"object","required":["decision"],"additionalProperties":false,
	 "properties":{"decision":{"type":"string","enum":["Pending","Hold","Ship"]}}}}
]'

fn show(label string, docs hashish.VroomDocuments) ! {
	session := docs.attempt()!
	checks := session.open('checks', 'billing')!
	defer { checks.release() }
	release := session.open('release', '')!
	defer { release.release() }
	values := docs.snapshot([checks, release])!
	n := values[0].as_map()['open']!.int()
	decision := values[1].as_map()['decision']!.str()
	println('${label}  |  ${n} open  |  ${decision}')
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-documents-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	docs := hashish.open_vroom_documents(root, 'may-release', definitions)!
	defer { docs.close() }
	review := docs.attempt()!
	checks := review.open('checks', 'billing')!
	release := review.open('release', '')!
	first := review.begin()!
	defer { first.discard() }
	first.put(checks, '{"open":1}')!
	first.put(release, '{"decision":"Hold"}')!
	first.commit()!
	show('Saved', docs)!
	draft := review.begin()!
	defer { draft.discard() }
	draft.put(checks, '{"open":0}')!
	draft.put(release, '{"decision":"Ship"}')!
	show('During edit', docs)!
	review.seal()
	if _ := draft.commit() { panic('A cancelled review was published') }
	show('After cancellation', docs)!
	fresh := docs.attempt()!
	rescan := fresh.open('checks', 'billing')!
	decision := fresh.open('release', '')!
	final := fresh.begin()!
	defer { final.discard() }
	final.put(rescan, '{"open":0}')!
	final.put(decision, '{"decision":"Ship"}')!
	final.commit()!
	docs.close()
	reopened := hashish.open_vroom_documents(root, 'may-release', definitions)!
	defer { reopened.close() }
	show('Reopened', reopened)!
}
