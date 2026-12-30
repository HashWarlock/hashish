module roomboard

import hashish.internal.dashboard
import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import rand
import time

struct PageGrants {
mut:
	role  string = 'admin'
	epoch i64    = 1
	clock i64    = 1000
}

struct PageLab {
	root   string
	scope  Scope
	g      &PageGrants
	host   Host
	mine   Hold
	other  Hold
	screen Screen
}

fn page_lab(role string, items []json2.Any, stored bool, w int, h int) !PageLab {
	root := os.join_path(os.temp_dir(), 'board-view-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	scope := Scope{ room: rand.uuid_v4(), board: rand.uuid_v4(), product: 'billing', principal: sha('Ann'), kind: 'person' }
	mut prefs := &PageGrants{}
	hosting := host(root, scope, fn [mut prefs] (who Scope, place string) Authority {
		if who.room != place || who.principal !in [sha('Ann'), sha('Bea')] { return Authority{} }
		is_me := who.principal == sha('Ann')
		return Authority{
			generation:   if is_me { prefs.epoch } else { i64(1) }
			kind:         kind_name
			visible:      true
			role:         if is_me { prefs.role } else { 'admin' }
			display_name: if is_me { 'Ann' } else { 'Bea' }
		}
	}, fn [mut prefs] () i64 { return prefs.clock })!
	mine := hosting.hold(scope, scope.room, true)!
	other := hosting.hold(Scope{ ...scope, principal: sha('Bea') }, scope.room, false)!
	if items.len > 0 { other.edit('add', items, 0)! }
	prefs.role = role
	camera := if stored { ?dashboard.BoardCamera(dashboard.BoardCamera{ zoom: 1 }) } else { none }
	view := screen(mine, ScreenSize{ width: w, height: h, stored: camera })!
	return PageLab{root, scope, prefs, hosting, mine, other, view}
}

fn (lab PageLab) close() {
	lab.screen.close()
	lab.mine.release()
	lab.other.release()
	lab.host.close()
	os.rmdir_all(lab.root) or {}
}

fn (lab PageLab) act(source string) !map[string]json2.Any {
	s := lab.screen
	return s.dispatch(s.tab, s.state.serial, parse_json(source)!)!.as_map()
}

fn test_page_history_and_guards() ! {
	lab := page_lab('admin', [], false, 980, 600)!
	defer { lab.close() }
	s := lab.screen
	before := s.view()!.as_map()
	assert str_field(before, 'people').contains('Ann (you)') && !str_field(before, 'people').contains(lab.scope.principal)
	stroke := '{"action":"gesture","points":[10,10,10.5,10.25,25,35,90,120]}'
	if _ := s.dispatch('another', 1, parse_json(stroke)!) {
		assert false
	}
	for bad in ['{"action":"gesture","points":[1,1],"role":"admin"}',
		'{"action":"gesture","points":[2,3],"second":[20,20]}',
		'{"action":"gesture","points":[1,1],"fingers":2}', '{"action":"gesture","points":[1,"1"]}',
		'{"action":"gesture","pan":"true","points":[0,0]}', '{"action":"refresh","principal":"Ann"}'] {
		if _ := lab.act(bad) {
			assert false
		}
	}
	assert lab.other.items()!.items.len == 0
	first := lab.act(stroke)!
	assert str_field(first, 'items').contains(' Q')
	if _ := s.dispatch(s.tab, 1, parse_json(stroke)!) {
		assert false
	}
	assert lab.mine.items()!.items.len == 1
	second := lab.act(stroke)!
	assert field(second, 'count').int() == 2
	lab.act('{"action":"gesture","points":[8,12],"cancelled":true}')!
	assert lab.mine.items()!.items.len == 2
	assert field(lab.act('{"action":"undo"}')!, 'count').int() == 1
	assert field(lab.act('{"action":"redo"}')!, 'count').int() == 2
	if _ := lab.act('{"action":"clear"}') {
		assert false
	}
	pending := lab.act('{"action":"ask"}')!
	id := str_field(pending, 'confirmation')
	assert id != ''
	clear := '{"action":"clear","confirmation":"' + id + '"}'
	lab.other.edit('add', [draw(parse_json('{"kind":"rect","x":5,"y":6,"w":20,"h":20}')!)!], -1)!
	if _ := lab.act(clear) {
		assert false
	}
	if _ := lab.act(clear) {
		assert false
	}
	assert lab.mine.items()!.items.len == 3
	code := str_field(lab.act('{"action":"ask"}')!, 'confirmation')
	assert field(lab.act('{"action":"clear","confirmation":"' + code + '"}')!, 'count').int() == 0
	assert !field(s.view()!.as_map(), 'undo').bool()
	lab.act('{"action":"ask"}')!
	mut prefs := lab.g
	prefs.epoch++
	if _ := s.view() {
		assert false
	}
	if _ := lab.act(stroke) {
		assert false
	}
	assert lab.mine.items()!.items.len == 0
}

fn test_page_reader_and_camera() ! {
	lab := page_lab('viewer', [], true, 900, 620)!
	defer { lab.close() }
	base := lab.screen.view()!.as_map()
	assert !field(base, 'draw').bool() && !field(base, 'wipe').bool()
	for key in ['tool', 'stroke', 'undo', 'redo', 'ask', 'clear', 'type', 'finish'] {
		if _ := lab.act('{"action":"' + key + '","value":"pen","text":"spoof"}') {
			assert false
		}
	}
	lab.act('{"action":"gesture","points":[5,9,25,24]}')!
	c := lab.screen.camera()!
	assert c.x == -20 && c.y == -15
	lab.act('{"action":"gesture","points":[10,10,0,10],"second":[30,10,40,10],"fingers":2}')!
	assert lab.screen.camera()!.zoom == 2
	lab.act('{"action":"wheel","x":1,"y":3,"delta":-1000}')!
	assert lab.screen.camera()!.zoom == 8
	lab.act('{"action":"fit"}')!
	assert lab.screen.camera()!.zoom == 1
	assert lab.mine.items()!.items.len == 0
	lab.other.look('bea', parse_json('{"viewport":{"x":1000,"y":2000,"w":400,"h":300},"cursor":null}')!)!
	view := lab.screen.view()!.as_map()
	key := str_field(view, 'people').all_after('data-canvas-present="').all_before('"')
	assert key.len == 64 && key != sha('Bea')
	follow := lab.act('{"action":"follow","value":"' + key + '"}')!
	assert str_field(follow, 'people').contains('aria-pressed="true"')
	assert lab.screen.camera()!.x > 900
	lab.other.leave('bea')!
	assert !lab.screen.view()!.json_str().contains('Bea')
	lab.screen.close()
	if _ := lab.screen.view() {
		assert false
	}
}

fn test_page_labels_and_stroke_splitting() ! {
	lab := page_lab('editor', [], true, 900, 600)!
	defer { lab.close() }
	lab.screen.view()!
	lab.act('{"action":"tool","value":"text"}')!
	click := '{"action":"gesture","points":[10,20]}'
	lab.act(click)!
	lab.act('{"action":"type","text":"Plan"}')!
	assert lab.mine.items()!.items.len == 0
	frame := lab.act('{"action":"finish","text":"Plan <script>&"}')!
	assert !str_field(frame, 'items').contains('<script>') && str_field(frame, 'items').contains('&lt;script&gt;')
	msg := lab.act(click)!
	assert str_field(msg, 'items') == '' && field(field(msg, 'editor').as_map(), 'shared').bool()
	id := str_field(field(msg, 'editor').as_map(), 'id')
	remote := lab.other.text_open(id)!
	defer { remote.close() }
	remote.splice(remote.snapshot()!.next, 0, 0, 'New ')!
	lab.act('{"action":"finish","text":"Plan <script>& today"}')!
	assert remote.snapshot()!.text == 'New Plan <script>& today'
	lab.act(click)!
	lab.other.edit('erase', [json2.Any(id)], -1)!
	lab.other.edit('restore', [json2.Any(id)], -1)!
	if _ := lab.act('{"action":"finish","text":"overwrite"}') {
		assert false
	}
	lab.act('{"action":"cancel"}')!
	lab.act('{"action":"tool","value":"pen"}')!
	mut samples := []json2.Any{}
	for n in 0 .. 2001 {
		samples << json2.Any(n * 3)
		samples << json2.Any(20)
	}
	lab.screen.dispatch(lab.screen.tab, lab.screen.state.serial, {
		'action': json2.Any('gesture')
		'points': samples
	})!
	assert lab.mine.items()!.items.len == 3
	assert field(lab.act('{"action":"undo"}')!, 'count').int() == 1
	lab.act('{"action":"tool","value":"eraser"}')!
	assert field(lab.act(click)!, 'count').int() == 0
	assert field(lab.act('{"action":"undo"}')!, 'count').int() == 1
	lab.act('{"action":"tool","value":"text"}')!
	lab.act('{"action":"gesture","points":[400,440]}')!
	lab.act('{"action":"type","text":"Draft"}')!
	before_cancel := lab.other.poll(0)!.through
	lab.act('{"action":"cancel"}')!
	assert lab.other.poll(before_cancel)!.events.any(str_field(it.as_map(), 'kind') == 'cancel')
	assert lab.other.items()!.items.len == 1
}

fn test_page_timing() ! {
	if os.getenv('HASHISH_BOARD_SCREEN_BENCH') != '1' { return }
	mut items := []json2.Any{}
	for i in 0 .. 100 {
		items << draw({
			'kind':  json2.Any('rect')
			'x':     (i % 10) * 60
			'y':     (i / 10) * 40
			'w':     45
			'h':     30
			'color': 'blue'
			'fill':  'tint'
		})!
	}
	lab := page_lab('editor', items, false, 960, 640)!
	defer { lab.close() }
	mut times := []json2.Any{}
	mut bytes := 0
	for i in 0 .. 110 {
		mut timer := time.new_stopwatch()
		view := json2.Any(lab.act('{"action":"pan","x":2,"y":-2}')!).json_str()
		elapsed := timer.elapsed().nanoseconds()
		if i >= 10 { times << json2.Any(elapsed) }
		bytes = view.len
	}
	println(json2.Any({
		'ns':        json2.Any(times)
		'lastBytes': bytes
	}).json_str())
}

// In-process test protocol for the isolated browser comparison. An input
// can create a synthetic fixture only. The root, users and board IDs are
// always minted here. Each fixture is disposed before accepting another.
fn page_fixture(input map[string]json2.Any) !PageLab {
	role := str_field(input, 'role')
	if role !in ['viewer', 'editor', 'admin'] { return error(invalid) }
	mut seed := []json2.Any{}
	for item in field(input, 'items').as_array() {
		mut m := item.as_map().clone()
		m.delete('author')
		m.delete('z')
		seed << json2.Any(m)
	}
	lab := page_lab(role, seed, field(input, 'identity').bool(), field(input, 'width').int(), field(input, 'height').int())!
	if field(input, 'peer').bool() {
		lab.other.look('bea', parse_json('{"viewport":{"x":1000,"y":2000,"w":400,"h":300},"cursor":null}')!)!
	}
	return lab
}

fn screen_emit(value json2.Any) {
	println(value.json_str())
	flush_stdout()
}

fn screen_request() !map[string]json2.Any {
	line := os.get_raw_line()
	if line.len == 0 {
		return {
			'op': json2.Any('quit')
		}
	}
	if line.len > 1048576 { return error(invalid) }
	return parse_json(line.trim_space())!.as_map()
}

// Report observed store changes and the actual motion stream to Pi's
// recording tick. Never synthesize a write from an attempted action.
fn browser_steps(lab PageLab) ! {
	defer { lab.close() }
	screen_emit({
		'view': lab.screen.view()!
	})
	mut after := i64(0)
	mut clock := lab.g
	for {
		cmd := screen_request()!
		op := str_field(cmd, 'op')
		if op == 'quit' || op == 'close' {
			screen_emit(json2.Any(true))
			return
		}
		if op == 'revoke' {
			clock.epoch++
			screen_emit(json2.Any(true))
			continue
		}
		clock.clock += 40
		before := lab.other.items()!
		event := field(cmd, 'event')
		ui := lab.screen.dispatch(str_field(cmd, 'tab'), field(cmd, 'serial').i64(), event) or {
			screen_emit({
				'refused': json2.Any(true)
			})
			continue
		}
		next := lab.other.items()!
		old_ids := before.items.map(str_field(it.as_map(), 'id'))
		new_ids := next.items.map(str_field(it.as_map(), 'id'))
		mut calls := []json2.Any{}
		poll := lab.other.poll(after)!
		after = poll.through
		for packet in poll.events {
			mut args := packet.as_map().clone()
			args.delete('who')
			calls << json2.Any({
				'method': json2.Any('sketch')
				'args':   args
			})
		}
		name := str_field(event.as_map(), 'action')
		if name == 'clear' && next.items.len == 0 && (before.items.len == 0 || next.revision > before.revision) {
			calls << json2.Any({
				'method': json2.Any('clear')
				'args':   json2.null
			})
		} else if next.revision != before.revision {
			mut ids := []json2.Any{}
			mut made := []json2.Any{}
			for id in old_ids { if id !in new_ids { ids << json2.Any(id) } }
			for value in next.items {
				mut row := value.as_map().clone()
				if str_field(row, 'id') in old_ids { continue }
				row.delete('author')
				row.delete('z')
				made << json2.Any(row)
			}
			if ids.len > 0 {
				calls << json2.Any({
					'method': json2.Any('erase')
					'args':   {
						'items': json2.Any(ids)
					}
				})
			} else if made.len > 0 {
				restored := name in ['undo', 'redo']
				values := if restored { made.map(field(it.as_map(), 'id')) } else { made }
				calls << json2.Any({
					'method': json2.Any(if restored { 'restore' } else { 'add' })
					'args':   {
						'items': json2.Any(values)
					}
				})
			} else {
				calls << json2.Any({
					'method': json2.Any('change')
					'args':   json2.null
				})
			}
		}
		screen_emit({
			'view':  ui
			'calls': json2.Any(calls)
		})
	}
}

fn test_browser_board_pipe() ! {
	if os.getenv('HASHISH_BOARD_TEST_PIPE') != '1' { return }
	screen_emit({
		'shell': json2.Any(screen_shell('Plan')!)
		'css':   screen_styles()
	})
	for {
		input := screen_request()!
		cmd := str_field(input, 'op')
		if cmd == 'quit' { break }
		if cmd != 'open' { return error(invalid) }
		browser_steps(page_fixture(input)!)!
	}
}
