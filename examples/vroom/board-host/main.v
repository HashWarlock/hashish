module main

import crypto.sha256
import hashish
import json2
import os
import rand
import time

struct Policy {
mut:
	revoked bool
}

fn principal(name string) string {
	return 'sha256:' + sha256.hexhash(name)
}

fn main() {
	run() or {
		eprintln('Board host example failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-team-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	scope := hashish.VroomBoardScope{ product: 'billing', room: rand.uuid_v4(), board: rand.uuid_v4(), kind: 'person', principal: principal('Ann') }
	guest := hashish.VroomBoardScope{ ...scope, principal: principal('Ben') }
	// The serialized host owns both identities and the current role lookup.
	mut policy := &Policy{}
	host := hashish.vroom_board_host(root, scope, fn [scope, guest, mut policy] (actor hashish.VroomBoardScope, workspace string) hashish.VroomBoardAuthority {
		if workspace != scope.room || (actor != scope && (actor != guest || policy.revoked)) {
			return hashish.VroomBoardAuthority{}
		}
		return hashish.VroomBoardAuthority{
			generation:   1
			kind:         hashish.vroom_board_kind
			role:         if actor == scope {
				'admin'
			} else {
				'viewer'
			}
			visible:      true
			send:         actor == scope
			session:      workspace
			title:        'Gateway'
			display_name: if actor == scope { 'Ann' } else { 'Ben' }
		}
	}, fn () i64 { return time.now().unix_milli() })!
	defer { host.close() }
	ann := host.hold(scope, scope.room, true)!
	ben := host.hold(guest, scope.room, false)!
	ann.edit('add', [json2.decode[json2.Any]('{"id":"title","x":0,"y":0,"w":200,"h":30,"rotation":0,"style":{"color":"blue","stroke":"thin","fill":"none"},"body":{"kind":"text","text":"Gateway","size":24}}')!], 0)!
	assert ben.items()!.revision == 1
	ben.look('desk', json2.decode[json2.Any]('{"viewport":{"x":0,"y":0,"w":800,"h":600},"cursor":{"x":15,"y":10}}')!)!
	assert ann.here()!.viewers.len == 1
	println('Ben joined the billing board.')
	title := ann.text_open('title')!
	updated := title.splice(1, 7, 0, ' review')!
	assert ben.items()!.revision == updated.revision && host.stats().snapshots == 1
	assert ben.text_open('title')!.snapshot()!.text == updated.text
	println('Both viewers see "${updated.text}" at revision ${updated.revision}.')
	send := ann.prepare(json2.decode[json2.Any]('{"region":{"x":0,"y":0,"w":200,"h":30},"requestId":"demo","note":"Review the gateway"}')!)!
	model := hashish.VroomTurnHost{
		model:     'local'
		version:   1
		authorize: fn (action string, id string) bool { return action == 'model' && id == 'local' }
		generate:  fn (args json2.Any) !json2.Any {
			messages := (args.as_map()['messages']!).as_array()
			assert messages.len == 1
			text := (messages[0].as_map()['content']!).str()
			assert text.starts_with('<sender kind="person"') && text.contains('<note>Review the gateway</note>') && !text.contains(principal('Ann'))
			return {
				'answer': json2.Any('Review received')
			}
		}
	}
	queue := hashish.open_vroom_turns(root, scope.room, 'create', scope.product, model, [])!
	id := hashish.vroom_board_send(send, queue)!
	queue.close()
	reopened := hashish.open_vroom_turns(root, scope.room, 'write', scope.product, model, [])!
	defer { reopened.close() }
	assert hashish.vroom_board_send(send, reopened)! == id
	for _ in 0 .. 4 {
		if reopened.step()! is json2.Null { break }
	}
	assert reopened.answer(id)!.json_str().contains('Review received')
	assert reopened.step()! is json2.Null
	println('One review survived a queue restart and a retry.')
	policy.revoked = true
	assert ann.here()!.viewers.len == 0
	if _ := ben.items() { return error('Revoked viewer still has access') }
	println('Access revoked. Ben disappeared from the viewer list and lost read access.')
	ben.release()
	ann.release()
}
