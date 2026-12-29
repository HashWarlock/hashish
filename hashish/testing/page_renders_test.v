module testing

import hashish.internal.roomsearch
import json2
import os
import time

struct RenderRead {
	name   string
	values []RenderKey
}

struct RenderPhase {
	nodes []RenderNode
	reads []RenderRead
}

struct PickerScreen {
	rows  []roomsearch.PickerAccount
	size  int
	drawn []RenderKey
	view  []RenderKey
}

struct RenderReference {
	revision string
	phases   []RenderPhase
	screens  []PickerScreen
}

fn render_reference() !RenderReference {
	src := $embed_file('@VMODROOT/hashish/testing/testdata/pi-page-renders.json').to_string()
	ref := json2.decode[RenderReference](src, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return ref
}

@[heap]
struct RenderDriver {
mut:
	events []BrowserEvent
	stale  bool
}

fn (mut d RenderDriver) reply(req BrowserRequest) !BrowserReply {
	return BrowserReply{
		page: req.page
		sequence: req.sequence - int(d.stale)
		ok: true
		events: d.events
	}
}

fn (mut d RenderDriver) start(c CaseWaits) !Browser {
	return start_browser(c, new_page_errors(false, ''), Viewport{}, fn [mut d] (req BrowserRequest) !BrowserReply {
		return d.reply(req)!
	})!
}

fn test_component_keys_match_the_pinned_commit_hook_and_drain() ! {
	ref := render_reference()!
	assert ref.phases.len == 51
	mut d := &RenderDriver{}
	c := new_case_waits('renders')
	defer { c.end(false) }
	b := d.start(c)!
	defer { b.close() or {} }
	mut reads := 0
	for i, phase in ref.phases {
		if phase.nodes.len > 0 {
			d.events = render_events(phase.nodes)!
			b.open('/review')!
		}
		for item in phase.reads {
			assert b.rendered(item.name)! == item.values, 'phase ${i}, ${item.name}'
			reads++
		}
	}
	assert reads == 107
	assert b.state.console.len == 0 && b.state.renders.total == 0
	eprintln('Matched Pi render order and keys in ${reads} reads over ${ref.phases.len} phases.')
}

fn test_model_rows_reuse_after_a_provider_joins() ! {
	ref := render_reference()!
	assert ref.screens.map(it.size) == [30, 31, 31, 41]
	assert ref.screens.map(it.drawn.len) == [30, 1, 0, 10]
	mut d := &RenderDriver{}
	c := new_case_waits('picker')
	defer { c.end(false) }
	b := d.start(c)!
	defer { b.close() or {} }
	mut picker := roomsearch.model_picker([], fn (name string) string { return name })!
	mut before := map[string]roomsearch.PickerMatch{}
	for i, screen in ref.screens {
		picker = picker.refresh(screen.rows)!
		result := picker.rank('')!
		assert result.grouped && result.matches.len == screen.size
		mut nodes := [RenderNode{}, RenderNode{depth: 1, kind: .component,
			name: 'ModelPickerView', previous: i > 0, worked: true}]
		mut current := map[string]roomsearch.PickerMatch{}
		for hit in result.matches {
			nodes << RenderNode{depth: 2, kind: .memo, key: hit.key}
			nodes << RenderNode{depth: 3, kind: .component, name: 'ModelRow',
				previous: hit.key in before, worked: before[hit.key] != hit}
			current[hit.key] = hit
		}
		before = current.move()
		d.events = render_events(nodes)!
		b.open('/models')!
		assert b.rendered('ModelRow')! == screen.drawn
		assert b.rendered('ModelPickerView')! == screen.view
	}
	assert b.rendered('ModelRow')!.len == 0
	eprintln('Matched 30/30, 1/31, 0/31 and 10/41 rendered provider rows and their exact keys.')
}

fn test_render_batches_are_atomic_and_bounded() ! {
	mut d := &RenderDriver{}
	c := new_case_waits('bounded')
	defer { c.end(false) }
	b := d.start(c)!
	keep := BrowserEvent{'render', 'Row\nfirst'}
	d.events = [keep, BrowserEvent{'log', 'visible'}]
	b.open('/ok')!
	d.stale = true
	if _ := b.open('/stale') { assert false }
	d.stale = false
	for bad in [[keep, BrowserEvent{'render','Row\nBearer private'}],
		[keep, BrowserEvent{'render','\u0000'}], [keep, BrowserEvent{'render','x'.repeat(1025)}],
		[keep, BrowserEvent{'other','x'}], [keep, BrowserEvent{'render',[u8(0xff)].bytestr()}],
		[]BrowserEvent{len: 65, init: BrowserEvent{'log','x'}},
		[]BrowserEvent{len: 4096, init: keep}] {
		d.events = bad
		if _ := b.open('/bad') { assert false }
	}
	assert b.state.console == ['visible']
	if _ := b.rendered('Row\nforged') { assert false }
	assert b.rendered('Row')! == [RenderKey{true, 'first'}]
	d.events = []BrowserEvent{len: 4096, init: keep}
	b.open('/full')!
	assert b.rendered('Row')!.len == 4096
	b.open('/again')!
	assert b.rendered('Row')!.len == 4096
	b.close()!
	if _ := b.rendered('Row') { assert false }
	canceled := new_case_waits('canceled')
	d.events = [keep]
	done := d.start(canceled)!
	canceled.end(true)
	if _ := done.rendered('Row') { assert false }
	done.close()!
	for nodes in [ []RenderNode{}, [RenderNode{depth: 1}], [RenderNode{}, RenderNode{}],
		[RenderNode{}, RenderNode{depth: 2}], [RenderNode{kind: .component, name: 'Row\nbroken'}],
		[]RenderNode{len: 130, init: RenderNode{depth: index}} ] {
		if _ := render_events(nodes) { assert false }
	}
}

fn test_linked_render_data_stays_with_the_live_sign_in() ! {
	host := test_server(Options{})!
	defer { host.close() or {} }
	cases := new_case_waits('sessions')
	defer { cases.end(false) }
	site := host.loopback(ListenerOptions{})!
	driver := fn (client LocalClient, req BrowserRequest) !BrowserReply {
		mut events := []BrowserEvent{}
		if req.action == 'open' {
			key := if req.target == '/secret' { client.state.token } else { req.target }
			events = render_events([RenderNode{kind: .component, name: 'Row', key: key}])!
		}
		return BrowserReply{ page: req.page, sequence: req.sequence, ok: true, events: events }
	}
	a := site.link_page(cases, PageOptions{person: 'owner'}, driver)!
	b := site.link_page(cases, PageOptions{person: 'owner'}, driver)!
	a.open('/first')!
	b.open('/second')!
	if _ := b.open('/secret') { assert false }
	assert b.rendered('Row')! == [RenderKey{true, '/second'}]
	assert b.rendered('Row')!.len == 0
	a.client.close()
	if _ := a.rendered('Row') { assert false }
	if _ := a.browser.rendered('Row') { assert false }
	b.open('/live')!
	assert b.rendered('Row')! == [RenderKey{true, '/live'}]
	a.close()!
	b.close()!
	eprintln('Linked pages isolated keys and denied credentials, stale sessions and reads after revocation.')
}

fn test_measure_render_events_for_an_incremental_list() ! {
	if os.getenv('HASHISH_RENDER_BENCH') != '1' { return }
	mut nodes := [RenderNode{}]
	for i in 0 .. 1000 {
		nodes << RenderNode{kind: .memo, depth: 1, key: 'row-${i}'}
		nodes << RenderNode{kind: .component, name: 'Row', depth: 2, previous: true, worked: i % 100 == 0}
	}
	mut values := []i64{}
	for i in 0 .. 33 {
		mut timer := time.new_stopwatch()
		batch := render_batch(render_events(nodes)!)!
		mut q := RenderQueue{}
		q.append(batch)
		changed := q.take('Row')
		elapsed := timer.elapsed().nanoseconds()
		assert changed.len == 10 && changed[9] == RenderKey{true, 'row-900'}
		if i >= 3 { values << elapsed }
	}
	println(json2.encode({'render_ns': values}))
}
