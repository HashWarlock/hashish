module roomboard

// Pi canvas/here.ts. Holds, published viewports and remembered pointers
// are ephemeral and scoped to a single workspace of a single board.
import hashish.internal.contracts
import hashish.internal.model { field, parse_json }
import json2

struct Sight {
	id         string
	owner      string
	tab        string
	scope      Scope
	generation i64
mut:
	current   string
	published string
	cursor    string
	since     i64
}

struct Last {
	generation i64
	point      string
}

struct Place {
mut:
	views   []Sight
	last    map[string]Last
	version i64
	due     i64
	last_ms i64
	channel &Channel = &Channel{}
}

pub struct Listing {
pub:
	version i64
	viewers []json2.Any
}

fn (mut p Place) reset() {
	p.views.clear()
	p.last.clear()
	p.due = 0
	p.version++
	p.channel = &Channel{}
}

fn (mut p Place) publish() {
	mut changed := false
	for mut view in p.views {
		if view.published != view.current {
			view.published = view.current
			changed = true
		}
	}
	p.due = 0
	if changed { p.version++ }
}

fn (mut p Place) remove(i int, remember bool) {
	v := p.views[i]
	if remember && v.cursor != '' {
		if v.owner !in p.last && p.last.len >= 2048 { p.last.delete(p.last.keys()[0]) }
		p.last[v.owner] = Last{v.generation, v.cursor}
	} else if !remember {
		p.last.delete(v.owner)
	}
	p.views.delete(i)
	p.version++
}

fn (mut p Place) drop(id string) {
	for i := p.views.len - 1; i >= 0; i-- {
		if p.views[i].id == id { p.remove(i, true) }
	}
	p.publish()
}

fn valid_tab(tab string) bool {
	if tab.len < 1 || tab.len > 64 { return false }
	for b in tab.bytes() {
		if !((b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95 || b == 45) {
			return false
		}
	}
	return true
}

fn (s Hold) refresh() !(Authority, i64) {
	a := s.access()!
	s.b.active() or { return error(unavailable) }
	mut p := s.place
	now := s.host.clock()
	if now < p.last_ms || now > 9007199254740891 { return error(unavailable) }
	p.last_ms = now
	for i := p.views.len - 1; i >= 0; i-- {
		v := p.views[i]
		live := s.host.resolve(v.scope, s.workspace)
		if !contracts.board_view_live(v.id in s.host.state.holders, s.host.address == v.scope.file(),
			live.grant(v.scope, s.workspace).read, v.generation, live.generation) {
			p.remove(i, false)
		}
	}
	if p.due > 0 && now >= p.due { p.publish() }
	s.b.finish(0, a.generation)!
	return a, now
}

fn viewport_of(value json2.Any) ! {
	if value !is map[string]json2.Any { return error(invalid) }
	d := value.as_map()
	if d.len != 4 { return error(invalid) }
	for k in ['x', 'y', 'w', 'h'] { box_value(k, field(d, k))! }
}

fn validate_look(input json2.Any) ! {
	if input !is map[string]json2.Any { return error(invalid) }
	m := input.as_map()
	if m.len != 2 || 'cursor' !in m { return error(invalid) }
	viewport_of(field(m, 'viewport'))!
	cursor := field(m, 'cursor')
	if cursor is json2.Null { return }
	if cursor !is map[string]json2.Any { return error(invalid) }
	pos := cursor.as_map()
	if pos.len != 2 { return error(invalid) }
	for k in ['x', 'y'] { box_value(k, field(pos, k))! }
}

// The host binds the tab and actor. A payload contains only viewport
// and cursor. The first look publishes immediately, motion within 100 ms.
pub fn (s Hold) look(tab string, input json2.Any) ! {
	if !valid_tab(tab) { return error(invalid) }
	validate_look(input)!
	a, now := s.refresh()!
	mut p := s.place
	scope := s.b.scope
	owner := scope.author()
	mut index := -1
	for i, v in p.views {
		if v.owner == owner && v.tab == tab {
			if v.id != s.id { return error(unavailable) }
			index = i
			break
		}
	}
	first := index < 0
	if first {
		if p.views.len >= 1024 { return error(unavailable) }
		index = p.views.len
		p.views << Sight{ id: s.id, owner: owner, tab: tab, scope: scope, generation: a.generation, since: now }
	}
	mut view := p.views[index]
	last := p.last[owner] or { Last{} }
	cursor := field(input.as_map(), 'cursor')
	mode := contracts.board_resume(cursor !is json2.Null, view.cursor != '', last.point != '' && a.generation == last.generation,
		a.generation == view.generation)
	view.cursor = match mode {
		1 { cursor.json_str() }
		2 { view.cursor }
		3 { last.point }
		else { '' }
	}
	pos := if view.cursor == '' { json2.Any(json2.null) } else { parse_json(view.cursor)! }
	row := json2.Any({
		'tab':      json2.Any(tab)
		'name':     if scope.kind == 'person' { a.display_name } else { '' }
		'by':       parse_json(owner)!
		'viewport': field(input.as_map(), 'viewport')
		'cursor':   pos
		'since':    view.since
	})
	view.current = row.json_str()
	p.views[index] = view
	p.due = contracts.board_publish(now, p.due, first, false)
	if p.due == 0 { p.publish() }
}

pub fn (s Hold) leave(tab string) ! {
	if !valid_tab(tab) { return error(invalid) }
	_, now := s.refresh()!
	mut p := s.place
	for i, v in p.views {
		if v.tab == tab && v.id == s.id {
			p.remove(i, true)
			p.due = contracts.board_publish(now, p.due, false, true)
			p.publish()
			return
		}
	}
}

pub fn (s Hold) here() !Listing {
	s.refresh()!
	p := s.place
	mut rows := []json2.Any{cap: p.views.len}
	for view in p.views {
		if view.published != '' { rows << parse_json(view.published)! }
	}
	return Listing{p.version, rows}
}
