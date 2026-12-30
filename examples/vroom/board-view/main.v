module main

import crypto.sha256
import hashish
import json2
import os
import rand
import time

// The same projection and dispatch functions as a mounted browser. No
// network, accounts, secrets or permanent storage needed for this example.
fn main() {
	demo() or {
		eprintln('Board view example failed')
		exit(1)
	}
}

fn apply_event(screen hashish.VroomBoardScreen, prior json2.Any, event string) !json2.Any {
	frame := prior.as_map()
	return screen.dispatch((frame['tab']!).str(), (frame['serial']!).i64(), json2.decode[json2.Any](event)!)!
}

fn demo() ! {
	root := os.join_path(os.temp_dir(), 'checkout-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	owner := hashish.VroomBoardScope{ product: 'checkout', room: rand.uuid_v4(), board: rand.uuid_v4(), kind: 'person', principal: 'sha256:' + sha256.hexhash('Ann') }
	guest := hashish.VroomBoardScope{ ...owner, principal: 'sha256:' + sha256.hexhash('Bea') }
	host := hashish.vroom_board_host(root, owner, fn [owner, guest] (who hashish.VroomBoardScope, where string) hashish.VroomBoardAuthority {
		if where != owner.room || (who != owner && who != guest) {
			return hashish.VroomBoardAuthority{}
		}
		return hashish.VroomBoardAuthority{
			generation:   1
			kind:         hashish.vroom_board_kind
			role:         if who == owner { 'admin' } else { 'viewer' }
			visible:      true
			display_name: if who == owner { 'Ann' } else { 'Bea' }
		}
	}, fn () i64 { return time.now().unix_milli() })!
	defer { host.close() }
	mine := host.hold(owner, owner.room, true)!
	defer { mine.release() }
	other := host.hold(guest, guest.room, false)!
	defer { other.release() }
	size := hashish.VroomBoardScreenSize{ width: 1080, height: 720 }
	desk := hashish.vroom_board_screen(mine, size)!
	defer { desk.close() }
	peer := hashish.vroom_board_screen(other, size)!
	defer { peer.close() }
	assert hashish.vroom_board_shell('Checkout')!.contains('Checkout')
	assert hashish.vroom_board_styles().contains('.vb-tools')
	assert hashish.vroom_board_module().contains('mountBoard')
	first := desk.view()!
	println('Checkout board opened.')
	typed := apply_event(desk, first, '{"action":"tool","value":"text"}')!
	start := apply_event(desk, typed, '{"action":"gesture","points":[30,50]}')!
	done := apply_event(desk, start, '{"action":"finish","text":"Release Friday"}')!
	read := peer.view()!.as_map()
	assert !(read['draw']!).bool()
	assert (read['items']!).str().contains('Release Friday')
	println('Added a release note. The second viewer sees it.')
	apply_event(desk, done, '{"action":"undo"}')!
	assert (peer.view()!.as_map()['count']!).int() == 0
	if _ := apply_event(desk, done, '{"action":"undo"}') {
		return error('Replayed ticket')
	}
	println('Undo removed the note. A repeated command was refused.')
}
