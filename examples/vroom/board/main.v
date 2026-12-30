module main

import crypto.sha256
import hashish
import json2
import os
import rand
import time

// Synthetic identities for a local demo. A real host reads current product
// and room permissions from its authenticated session on every check.
fn principal(name string) string {
	return 'sha256:' + sha256.hexhash(name)
}

fn access(s hashish.VroomBoardScope) hashish.VroomBoardGrant {
	owner := s.principal == principal('owner')
	return hashish.VroomBoardGrant{ generation: 1, read: owner || s.principal == principal('viewer'), draw: owner, make: owner }
}

fn main() {
	run() or {
		eprintln('Board example failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-demo-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	scope := hashish.VroomBoardScope{ product: 'billing', room: rand.uuid_v4(), board: rand.uuid_v4(), kind: 'person', principal: principal('owner') }
	editor := hashish.open_vroom_board(root, scope, true, access)!
	item := hashish.vroom_board_draw({
		'kind':  json2.Any('rect')
		'x':     18
		'y':     10
		'w':     160
		'h':     60
		'color': 'orange'
		'fill':  'tint'
	})!
	id := item.as_map()['id'] or { return error('Missing board ID') }
	created := editor.edit('add', [item], 0)!
	editor.close()
	println('Saved gateway at revision ${created.revision}')
	viewer := hashish.open_vroom_board(root, hashish.VroomBoardScope{ ...scope, principal: principal('viewer') }, false, access)!
	defer { viewer.close() }
	page := viewer.read(hashish.VroomBoardRead{})!
	assert page.items.len == 1 && page.revision == 1
	if _ := viewer.edit('erase', [id], page.revision) {
		return error('Viewer edited the board')
	} else {
		assert err.msg() == 'Board unavailable'
		println('Viewer reopened one item. Erase refused.')
	}
	reopened := hashish.open_vroom_board(root, scope, false, access)!
	defer { reopened.close() }
	relay := reopened.relay(fn () i64 { return time.now().unix_milli() })!
	assert relay.send(reopened, {
		'kind': json2.Any('cursor')
		'x':    120
		'y':    10
	})!
	live := relay.poll(viewer, 0)!
	assert live.events.len == 1
	assert viewer.read(hashish.VroomBoardRead{})!.revision == page.revision
	println('Viewer received the live cursor. Saved revision unchanged.')
	moved := reopened.edit('change', [json2.Any({
		'item': id
		'x':    120
	})], page.revision)!
	assert moved.modified
	undone := reopened.undo(moved.revision)!
	assert undone.modified
	report := viewer.read(hashish.VroomBoardRead{})!
	x := report.items[0].as_map()['x'] or { return error('Missing coordinate') }
	assert x.int() == 18 && report.revision == 3
	img := hashish.vroom_board_picture(report.items)!
	assert img.png()!.len > 50 && img.left == 0
	println('Rendered ${img.width} by ${img.height} PNG')
	println('Move undone. Viewer sees x = ${x.int()} at revision ${report.revision}')
}
