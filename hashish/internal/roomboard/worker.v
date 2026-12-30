module roomboard

// The worker receives authenticated session identity and a trusted route
// resolver. Tool JSON cannot specify a caller, filesystem, role or grant.
// See Pi canvas/worker.ts and harness/get-thing.ts.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field, strings_any, valid_principal, valid_uuid }
import hashish.internal.roomfs
import json2
import os
import time

pub const worker_names = ['pi__canvas__board__make', 'pi__canvas__board__view',
	'pi__canvas__board__read', 'pi__canvas__board__draw', 'pi__canvas__board__change',
	'pi__canvas__board__erase']

pub struct Agent {
pub:
	product   string
	principal string
	session   string
}

pub struct Destination {
pub:
	host      Host @[required]
	home      string
	workspace string
	board     string
}

// Both callbacks must apply reference visibility and workspace policy.
// Reserve a fresh board for a make. Never grant its creator a role.
// A scheduler can service the same event loop during a walk's pause.
pub struct WorkerHost {
pub:
	locate  fn (Agent, string) !Destination         @[required]
	reserve fn (Agent, string, string) !Destination @[required]
	stopped fn () bool = fn () bool { return false }
	pause   fn (int) ! = fn (ms int) ! { time.sleep(ms * time.millisecond) }
}

@[noinit]
pub struct Worker {
	root   string
	actor  Agent
	broker WorkerHost
}

pub struct Answer {
pub:
	output            []json2.Any
	structured_output json2.Any
	subject           json2.Any
	replay_safe       bool
}

pub fn worker(root string, actor Agent, broker WorkerHost) !Worker {
	if root == '' || root.contains('\x00') || !roomfs.valid_product(actor.product)
		|| !valid_principal(actor.principal) || !roomfs.valid_room(actor.session) {
		return error(unavailable)
	}
	return Worker{os.abs_path(root), actor, broker}
}

struct Call {
	worker Worker
	hold   Hold
	slot   int
	epoch  i64
}

fn (w Worker) open_call(slot int, board string, workspace string, title string) !Call {
	if w.broker.stopped() { return error(unavailable) }
	dest := if slot == 1 {
		w.broker.reserve(w.actor, workspace, title) or { return error(unavailable) }
	} else {
		w.broker.locate(w.actor, board) or { return error(unavailable) }
	}
	if os.abs_path(dest.host.root) != w.root || !valid_uuid(dest.board) || !roomfs.valid_room(dest.home)
		|| (slot == 1 && (workspace != dest.home || dest.workspace != workspace))
		|| (slot != 1 && (dest.board != board || (dest.workspace != w.actor.session && dest.workspace != dest.home)))
		|| w.broker.stopped() {
		return error(unavailable)
	}
	scope := Scope{ product: w.actor.product, principal: w.actor.principal, session: w.actor.session, kind: 'agent', room: dest.home, board: dest.board }
	s := dest.host.hold(scope, dest.workspace, slot == 1) or { return error(unavailable) }
	mut admitted := false
	defer { if !admitted { s.release() } }
	a := s.access()!
	call := Call{w, s, slot, a.generation}
	if !call.granted(a) {
		if slot >= 4 && !w.broker.stopped() && !a.grant(scope, dest.workspace).draw {
			// Give a remedy only for a readable board, never an existence oracle.
			s.members()!
			return error('you may read ' + board + ' but not draw it (pi__things__workspace__ask_elevation asks for Admin for your session or a place above it)')
		}
		return error(unavailable)
	}
	admitted = true
	return call
}

fn (c Call) granted(a Authority) bool {
	s := c.hold
	scope := s.b.scope
	g := a.grant(scope, s.workspace)
	actor := c.worker.actor
	bound := s.live() && scope.session == actor.session && scope.principal == actor.principal
		&& scope.product == actor.product && scope.file() == s.host.address
	return contracts.board_worker_gate(c.slot, scope.kind == 'agent', bound, g.read, g.draw, g.make, c.epoch, a.generation, c.worker.broker.stopped())
}

fn (c Call) current() bool {
	a := c.hold.access() or { return false }
	return c.granted(a)
}

fn (c Call) answer(payload json2.Any, image ?json2.Any) !Answer {
	mut blocks := []json2.Any{}
	mut structured := payload.as_map().clone()
	if pic := image {
		blocks << pic
		structured['image'] = pic
	}
	blocks << json2.Any({
		'type': json2.Any('text')
		'text': encode(payload)
	})
	if contracts.board_worker_safe(c.slot) {
		c.hold.b.active() or { return error(unavailable) }
		if !c.current() { return error(unavailable) }
	}
	return Answer{blocks, json2.Any(structured), json2.Any({
		'board': json2.Any(c.hold.b.scope.board)
	}), contracts.board_worker_safe(c.slot)}
}

fn worker_args(slot int, input json2.Any) !map[string]json2.Any {
	if input !is map[string]json2.Any { return error(invalid) }
	d := input.as_map()
	keys := match slot {
		1 { ['name', 'workspace'] }
		2, 3 { ['board', 'after', 'region'] }
		4, 5, 6 { ['board', 'items'] }
		else { return error(invalid) }
	}
	for k, _ in d { if k !in keys { return error(invalid) } }
	if slot == 1 {
		title := str_field(d, 'name')
		if title == '' || title.len > 800 || !utf8.validate_str(title) || title.runes().len > 200 || title.contains('\x00')
			|| ('workspace' in d && !roomfs.valid_room(str_field(d, 'workspace'))) {
			return error(invalid)
		}
	} else if !valid_uuid(str_field(d, 'board')) {
		return error(invalid)
	}
	if slot >= 4 {
		items := field(d, 'items')
		if items !is []json2.Any { return error(invalid) }
		if items.len < 1 || items.len > 500 { return error(invalid) }
	}
	return d
}

// Call one installed tool in a fresh scope. Release the reference even
// when drawing, rendering or an authorization check fails.
pub fn (w Worker) call(name string, input json2.Any) !Answer {
	slot := worker_names.index(name) + 1
	d := worker_args(slot, input)!
	workspace := if 'workspace' in d { str_field(d, 'workspace') } else { w.actor.session }
	c := w.open_call(slot, str_field(d, 'board'), workspace, str_field(d, 'name'))!
	defer { c.hold.release() }
	if slot == 1 {
		return c.answer({
			'board': json2.Any(c.hold.b.scope.board)
		}, none)!
	}
	if contracts.board_worker_safe(slot) { return c.inspect(d)! }
	values := field(d, 'items').as_array()
	ids := c.apply(values) or {
		if err.msg() == 'notText' { return error('The item is no text') }
		return err
	}
	return c.answer({
		'items': json2.Any(strings_any(ids))
	}, none)!
}

fn (c Call) apply(input []json2.Any) ![]string {
	mut added := []json2.Any{}
	if c.slot == 4 {
		for item in input { added << draw(item)! }
		return c.walk(added)!
	}
	if !c.current() { return error(unavailable) }
	op := if c.slot == 5 { 'change' } else { 'erase' }
	receipt := c.hold.b.edit_at(op, input, -1, c.epoch)!
	return receipt.ids
}
