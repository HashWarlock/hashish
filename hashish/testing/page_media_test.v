module testing

import json2
import time

struct MediaReference {
	revision    string
	views       []Viewport
	queries     []string
	matches     [][]bool
	updates     []MediaUpdate
	transitions []string
}

struct MediaUpdate {
	op     string
	num    int
	key    string
	events []string
}

fn media_reference() !MediaReference {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-page-media.json').to_string()
	trace := json2.decode[MediaReference](raw, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.queries.len == 42 && trace.views.len == 10 && trace.matches.len == 10
	return trace
}

@[heap]
struct MediaLog {
mut:
	events []string
}

fn (mut log MediaLog) listener(key string) MediaListener {
	return fn [mut log, key] (change MediaChange) {
		log.events << key + ' ' + change.media + ' ' + change.matches.str()
	}
}

fn test_media_conditions_and_events_follow_pinned_queries() ! {
	trace := media_reference()!
	m := stand_in_media(trace.views[0])!
	defer { m.end() }
	mut queries := []MediaQuery{}
	for q in trace.queries {
		queries << m.match_media(q)!
	}
	for i, view in trace.views {
		m.set_viewport(view)!
		assert m.viewport() == view
		assert trace.matches[i].len == queries.len
		for j, q in queries {
			assert q.matches() == trace.matches[i][j], 'view ${i} ' + trace.queries[j]
		}
	}
	m.set_viewport(trace.views[0])!
	mut log := &MediaLog{}
	mut total := 0
	for step in trace.updates {
		q := queries[step.num]
		match step.op {
			'add' { q.listen(step.key, log.listener(step.key))! }
			'remove' { q.remove(step.key) }
			'on' { q.on_change(log.listener(step.key)) }
			'end' { m.end() }
			'view' { m.set_viewport(trace.views[step.num])! }
			else {
				assert false
			}
		}
		assert log.events == step.events, step.str()
		total += log.events.len
		log.events.clear()
	}
	assert total == 15 && trace.updates.len == 25
	println('Matched 420 Pi media answers, 25 lifecycle steps and 15 notifications.')
}

fn test_shared_narrow_query_and_viewport_isolation() ! {
	trace := media_reference()!
	m := stand_in_media(trace.views[0])!
	other := stand_in_media(trace.views[4])!
	a := m.narrow_query()
	b := m.narrow_query()
	assert a.matches() && !other.narrow_query().matches()
	mut log := &MediaLog{}
	for key in ['a', 'b'] {
		q := if key == 'a' { a } else { b }
		q.listen(key, fn [key, q, mut log] (_ MediaChange) {
			log.events << key + ' ' + q.matches().str()
		})!
	}
	assert m.host.heard.len == 1
	m.set_viewport(trace.views[1])!
	m.set_viewport(trace.views[2])!
	a.remove('a')
	m.set_viewport(trace.views[7])!
	b.remove('b')
	m.set_viewport(trace.views[3])!
	assert m.host.heard.len == 0 && log.events == trace.transitions
	assert other.viewport() == trace.views[4]
	if _ := stand_in_media(Viewport{ width: 0 }) {
		assert false
	}
	if _ := m.match_media('x'.repeat(2049)) {
		assert false
	}
	if _ := m.match_media('a\x00b') {
		assert false
	}
	m.set_viewport(Viewport{ height: 4097 }) or {
		assert m.viewport() == trace.views[3]
		return
	}
	assert false
}

fn test_media_hook_changes_a_snapshot_and_end_releases_listeners() ! {
	m := stand_in_media(Viewport{})!
	mut log := &MediaLog{}
	first := m.match_media('(width < 48rem)')!
	second := m.match_media('(width < 48rem)')!
	first.listen('a', fn [first, mut log] (_ MediaChange) {
		log.events << 'a'
		first.remove('b')
	})!
	first.listen('b', log.listener('b'))!
	first.listen('b', log.listener('wrong'))!
	first.listen('c', log.listener('c'))!
	hook := MediaListener(fn [first, second, mut log] (_ MediaChange) {
		log.events << 'hook'
		first.remove('c')
		second.remove('d')
	})
	first.on_change(hook)
	second.listen('d', log.listener('d'))!
	m.set_viewport(Viewport{ width: 600 })!
	assert log.events == ['hook', 'a', 'b (width < 48rem) true']
	m.end()
	m.end()
	assert m.host.heard.len == 0
	m.set_viewport(Viewport{ width: 768 })!
	first.listen('new', log.listener('new'))!
	m.set_viewport(Viewport{ width: 767 })!
	assert log.events.len == 4 && log.events.last() == 'new (width < 48rem) true'
	m.end()
}

fn test_media_listener_capacity_and_detachment() ! {
	m := stand_in_media(Viewport{})!
	mut log := &MediaLog{}
	mut lists := []MediaQuery{}
	for i in 0 .. 256 {
		q := m.match_media('(min-width:1000px)')!
		q.listen('same', log.listener(i.str()))!
		lists << q
	}
	extra := m.match_media('(hover:hover)')!
	mut refused := false
	extra.listen('more', log.listener('extra')) or { refused = true }
	assert refused && m.host.heard.len == 256
	lists[100].remove('same')
	extra.listen('more', log.listener('extra'))!
	m.set_viewport(Viewport{ width: 520 })!
	assert log.events.len == 255 && !log.events.any(it.starts_with('100 '))
	m.end()
	q := m.narrow_query()
	for i in 0 .. 256 {
		q.listen(i.str(), log.listener(i.str()))!
	}
	q.listen('0', log.listener('ignored'))!
	refused = false
	q.listen('256', log.listener('extra')) or { refused = true }
	assert refused && q.state.listeners.len == 256
	m.end()
	assert m.host.heard.len == 0 && q.state.listeners.len == 0
	assert m.host.heard.cap == 0 && q.state.listeners.cap == 0
}

fn test_measure_stand_in_media_snapshots() ! {
	trace := media_reference()!
	m := stand_in_media(trace.views[0])!
	mut queries := []MediaQuery{}
	for q in trace.queries {
		queries << m.match_media(q)!
	}
	mut samples := []i64{}
	mut expected := 0
	for row in trace.matches {
		for answer in row { if answer { expected++ } }
	}
	for _ in 0 .. 30 {
		mut count := 0
		timer := time.new_stopwatch()
		for view in trace.views {
			m.set_viewport(view)!
			for q in queries {
				if q.matches() { count++ }
			}
		}
		samples << timer.elapsed().nanoseconds()
		assert count == expected
	}
	println(json2.encode({
		'media_420_ns': samples
	}))
}
