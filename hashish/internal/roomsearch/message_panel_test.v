module roomsearch

import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import rand

struct PanelProbe {
mut:
	deny        bool
	read        bool   = true
	title       string = 'Synthetic title'
	opened      []i64
	during_read ?fn ()
	replace     bool
}

fn panel_corpus() ![]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/roomsearch/testdata/pi-search-panel.json').to_string()
	trace := parse_json(raw)!.as_map()
	assert str_field(trace, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	samples := field(trace, 'cases').as_array()
	assert samples.len == 6
	return samples
}

fn panel_steps(group json2.Any) []json2.Any {
	return field(group.as_map(), 'steps').as_array()
}

fn shown(group json2.Any, i int) string {
	return str_field(panel_steps(group)[i].as_map(), 'status')
}

fn panel_dir() !string {
	root := os.join_path(os.temp_dir(), 'vroom-command-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn (mut probe PanelProbe) setup(root string) !SearchClient {
	host := open_sessions(root, 'billing', 'startup', fn [mut probe] (_ string, _ string, _ string, _ i64, action string) SearchAccess {
		if action == 'search' { return SearchAccess{ allowed: !probe.deny } }
		if action == 'read' && probe.replace {
			probe.replace = false
			if callback := probe.during_read { callback() }
		}
		return SearchAccess{ allowed: action == 'read' && probe.read, title: probe.title, path: ['Synthetic project'] }
	})!
	client := host.person(SearchIdentity{sha('reader'), 'person', ''})!
	probe.during_read = fn [client] () { client.messages() }
	index := host.state.index
	key := HistoryKey{rand.uuid_v4(), 37}
	index.publish(key, HistoryBatch{index.lookup(key)!, 80, sha('tail'), [
		Spoken{1, 'user', 0, 'older pending'},
		Spoken{20, 'user', 0, 'Newer <strong>here</strong>'},
		Spoken{80, 'user', 0, 'Newer Deploy the fix'},
	]})!
	return client
}

fn (mut probe PanelProbe) bind(c SearchClient) ! {
	c.register(fn [mut probe] (_ string, room i64, id i64) ! {
		if room != 37 { return error('wrong conversation') }
		probe.opened << id
	})!
}

fn test_command_availability_select_query_and_clear_chip() ! {
	groups := panel_corpus()!
	root := panel_dir()!
	defer { os.rmdir_all(root) or {} }
	mut host := &PanelProbe{}
	c := host.setup(root)!
	defer { c.server.close() }
	assert field(groups[0].as_map(), 'calls').as_array().len == 0
	for raw in ['', 'deploy'] {
		if _ := c.message_action(raw) {
			assert false
		}
	}
	mut hidden := c.messages()
	assert hidden.input('deploy')!.debounce_ms == 0
	assert hidden.view().phase == 'hidden'
	host.bind(c)!
	steps := panel_steps(groups[1])
	row := c.message_action('deploy') or { return error('missing command') }
	assert row.title == field(steps[1].as_map(), 'choices').as_array()[0].str()
	assert c.view.results.len == 0
	mut p := c.messages()
	r := p.input(row.query)!
	assert r.debounce_ms == 200
	assert p.view().status == shown(groups[1], 2)
	answer := p.run(r)
	assert p.settle(answer)
	assert !p.settle(answer)
	assert p.view().status == shown(groups[1], 3)
	hit := p.view().hits[0]
	assert hit.label() == 'Synthetic title · Synthetic project'
	assert hit.excerpt('deploy', false)!.filter(it.strong).map(it.text) == ['Deploy']
	p.input('')!
	assert p.view().status == shown(groups[1], 4)
	if _ := c.open(hit.id) {
		assert false
	}
	p.close()
	normal := c.message_action('search messages') or { return error('missing command') }
	assert normal.query == '' && normal.title == field(steps[6].as_map(), 'choices').as_array()[0].str()
	mut reopened := c.messages()
	reopened.input(normal.query)!
	assert reopened.view().status == shown(groups[1], 8)
}

fn test_whole_word_markup_overlap_clipping_and_utf16_limits() ! {
	group := panel_corpus()![2]
	steps := panel_steps(group)
	row := field(steps.last().as_map(), 'rows').as_array()[0].as_map()
	hit := SearchHit{ snippet: str_field(row, 'snippet') }
	q := str_field(steps.last().as_map(), 'input')
	parts := hit.excerpt(q, false)!
	assert parts.map(it.text).join('') == hit.snippet
	assert parts.filter(it.strong).map(it.text) == field(row, 'bold').as_array().map(it.str())
	assert parts.last().text.contains('<b>literal</b>')
	clipped := hit.excerpt(q, true)!
	assert clipped[0].text == '…\u00a0' && clipped[1].text == 'Foo-bar'
	overlap := SearchHit{ snippet: '123 a-b/c d, café!' }
	assert overlap.excerpt('a/b b/c café', false)!.filter(it.strong).map(it.text) == [
		'a-b/c',
		'café',
	]
	assert overlap.excerpt('a\x00c', false)!.filter(it.strong).map(it.text) == ['a', 'c']
	assert overlap.excerpt('none', true)![0].text == overlap.snippet
	root := panel_dir()!
	defer { os.rmdir_all(root) or {} }
	mut host := &PanelProbe{}
	c := host.setup(root)!
	defer { c.server.close() }
	host.bind(c)!
	mut p := c.messages()
	assert p.input('\ufeff \t\n')!.debounce_ms == 0 && p.view().phase == 'idle'
	assert p.input('🙂'.repeat(100))!.debounce_ms == 200
	assert p.input('🙂'.repeat(100) + 'x')!.debounce_ms == 0 && p.view().phase == 'too_long'
	assert p.view().status == 'Enter up to 200 characters.'
}

fn test_out_of_order_replies_stale_panel_and_exact_navigation() ! {
	groups := panel_corpus()!
	root := panel_dir()!
	defer { os.rmdir_all(root) or {} }
	mut host := &PanelProbe{}
	c := host.setup(root)!
	defer { c.server.close() }
	host.bind(c)!
	for index in [3, 4] {
		group := groups[index]
		rows := panel_steps(group)
		mut p := c.messages()
		old := p.input(str_field(rows[3].as_map(), 'input'))!
		assert old.query == 'older'
		host.deny = index == 4
		delayed := p.run(old)
		assert delayed.ok == (index == 3)
		host.deny = false
		mut saved := p
		newer := p.input(str_field(rows[5].as_map(), 'input'))!
		assert !saved.run(old).ok
		assert !saved.settle(delayed)
		assert p.view().status == shown(group, 5)
		current := p.run(newer)
		mut pending := p
		assert p.settle(current)
		assert !pending.settle(current)
		pending.close()
		assert !p.settle(delayed)
		assert !p.run(old).ok
		view := p.view()
		assert view.status == shown(group, 6)
		expected := field(rows[6].as_map(), 'rows').as_array()
		assert view.hits.len == expected.len
		for i, result in view.hits {
			spec := expected[i].as_map()
			assert str_field(spec, 'href').contains('/read/' + result.conversation.str() + '/' + result.entry.str() + '?')
			assert result.label() == str_field(spec, 'title')
		}
		p.open(view.hits[1].id)!
		assert p.view().phase == 'hidden' && host.opened.last() == 20
	}
	mut previous := c.messages()
	a := previous.input('newer')!
	late := previous.run(a)
	mut latest := c.messages()
	b := latest.input('newer')!
	reply := latest.run(b)
	assert latest.settle(reply)
	assert !previous.settle(late)
	previous.close()
	hit := latest.view().hits[0]
	latest.open(hit.id)!
	assert host.opened == [i64(20), 20, 80]
}

fn test_error_retry_pending_clear_revocation_and_lost_provider() ! {
	group := panel_corpus()![5]
	root := panel_dir()!
	defer { os.rmdir_all(root) or {} }
	mut host := &PanelProbe{}
	c := host.setup(root)!
	defer { c.server.close() }
	host.bind(c)!
	mut p := c.messages()
	req := p.input('  empty')!
	host.deny = true
	failure := p.run(req)
	host.deny = false
	assert p.settle(failure)
	assert p.view().status == shown(group, 5)
	retry := p.retry()!
	assert p.view().status == shown(group, 6)
	result := p.run(retry)
	assert p.settle(result)
	assert p.view().status == shown(group, 7)
	w := p.input('pending')!
	delayed := p.run(w)
	p.input('')!
	assert !p.settle(delayed)
	assert p.view().status == shown(group, 11)
	a := p.input('newer')!
	first := p.run(a)
	assert p.settle(first)
	host.title = 'Current'
	assert p.view().hits[0].title == 'Current'
	host.read = false
	assert p.view().hits.len == 0 && p.view().phase == 'failed'
	if _ := c.open(first.hits[0].id) {
		assert false
	}
	host.read = true
	b := p.retry()!
	second := p.run(b)
	host.read = false
	assert p.settle(second)
	assert p.view().hits.len == 0
	host.read = true
	r := p.retry()!
	third := p.run(r)
	c.unregister()
	assert !p.settle(third)
	assert p.view().phase == 'hidden'
	host.bind(c)!
	mut live := c.messages()
	next := live.input('newer')!
	last := live.run(next)
	host.replace = true
	assert !live.settle(last)
	assert live.view().hits.len == 0 && host.opened.len == 0
}
