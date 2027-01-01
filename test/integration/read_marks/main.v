// A single approved viewer and room for the pinned Transcript callbacks.
// Each request starts a new process and reopens Vroom's real private store.
module main

import hashish.internal.contracts
import hashish.internal.model { sha }
import hashish.internal.readmarks
import os

const room = '112a3936-3521-4f12-95e1-3f1d72007169'

fn main() {
	if os.args.len != 5 {
		panic('Expected a temporary directory, reader, room and revision')
	}
	root, user, target, number := os.args[1], os.args[2], os.args[3], os.args[4]
	if user !in ['leo', 'anna'] || target != room {
		println('forbidden')
		return
	}
	if number == 'get' {
		marks := readmarks.read(root, 'dispatch', sha(user))!
		println(marks[room])
		return
	}
	at := number.int()
	// The fixture's four committed answers are the only readable rows.
	if at.str() != number || !contracts.read_mark_allowed(at, 0, 1500, at in [42, 900, 1200, 1500]) {
		println('invalid')
		return
	}
	println(readmarks.advance(root, 'dispatch', sha(user), room, at)!)
}
