module roomboard

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2
import rand

// New shapes already have validated board coordinates. A pencil's
// normalized points must be transformed back into board units for motion.
fn agent_sketch(item json2.Any) json2.Any {
	m := item.as_map()
	body := field(m, 'body').as_map()
	if str_field(body, 'kind') != 'pencil' {
		return {
			'kind': json2.Any('shape')
			'item': item
		}
	}
	mut points := []json2.Any{}
	for i, p in field(body, 'points').as_array() {
		x := i % 2 == 0
		origin := field(m, if x { 'x' } else { 'y' }).f64()
		extent := field(m, if x { 'w' } else { 'h' }).f64()
		points << board_numeric(origin + p.f64() * extent)
	}
	return {
		'kind':   json2.Any('stroke')
		'item':   field(m, 'id')
		'style':  field(m, 'style')
		'points': points
	}
}

fn (c Call) watched() bool {
	listing := c.hold.here() or { return false }
	for row in listing.viewers {
		if str_field(field(row.as_map(), 'by').as_map(), 'kind') == 'person' { return true }
	}
	return false
}

fn (c Call) step(item json2.Any, delay int) ! {
	m := item.as_map()
	c.hold.motion({
		'kind': json2.Any('cursor')
		'x':    field(m, 'x')
		'y':    field(m, 'y')
	})!
	c.hold.motion(agent_sketch(item))!
	c.worker.broker.pause(delay)!
}

fn (c Call) end_walk(tab string, items []json2.Any, committed bool) {
	outcome := contracts.board_walk_action(false, false, false, 0, true, committed)
	name := if outcome == 3 { 'end' } else { 'cancel' }
	for item in items {
		c.hold.motion({
			'kind': json2.Any(name)
			'item': field(item.as_map(), 'id')
		}) or { continue }
	}
	c.hold.leave(tab) or {}
}

fn (c Call) walk(items []json2.Any) ![]string {
	in_session := c.hold.workspace == c.worker.actor.session
	count := contracts.board_walk_count(items.len, in_session, in_session && c.watched())
	tab := 'agent-' + rand.uuid_v7()
	mut held := false
	if count > 0 && c.current() {
		viewport := region(items[..count])!
		held = true
		c.hold.look(tab, {
			'viewport': rect_data(viewport)
			'cursor':   json2.Any(json2.null)
		}) or { held = false }
	}
	mut committed := false
	defer { if held { c.end_walk(tab, items[..count], committed) } }
	mut moving := held
	mut index := 0
	for {
		action := contracts.board_walk_action(c.current(), c.worker.broker.stopped(), moving, count - index, false, false)
		if action == 0 { return error(unavailable) }
		if action == 2 { break }
		c.step(items[index], contracts.board_walk_delay(count)) or { moving = false }
		index++
	}
	receipt := c.hold.b.edit_at('add', items, -1, c.epoch)!
	committed = true
	return receipt.ids
}
