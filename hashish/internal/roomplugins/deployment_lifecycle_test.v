module roomplugins

import hashish.internal.model
import json2
import os
import rand
import time

fn publication_input(version string) string {
	digest := model.sha(version)
	return model.encode({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('review')
			'root':     'reviewed'
			'base':     false
			'approved': true
			'single':   false
			'manifest': '{"name":"team.review","version":"1.0","title":"Review","description":"Local changes"}'
			'facets':   json2.Any({
				'server': json2.Any(digest)
				'worker': digest
				'web':    digest
			})
		})])
		'problems': []json2.Any{}
	})
}

fn test_panel_publishes_one_record_for_four_hosts_and_preserves_unchanged_views() ! {
	dir := os.join_path(os.temp_dir(), 'deploy-panel-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	owner := model.sha('owner')
	h := plugin_deployment(dir, 'orders', owner, fn () i64 { return 2 }, fn (input string) !string {
		data := source_body(input)!
		assert source_list(data, 'load').len == 1 && source_list(data, 'remove').len == 0
		assert source_value(data, 'term').int() == 1 && source_value(data, 'grant').int() == 2
		return '{"failed":[]}'
	}, publication_input('first'))!
	defer { h.close() }
	h.start_web()!
	for id in ['one', 'two'] {
		notice := h.start_worker(id)!
		notice.publish()!
	}
	panel := h.owner_panel()!
	defer { panel.close() }
	view := panel.hold('person', owner)!
	peer := panel.hold('person', owner)!
	view.watch('plugins', true)!
	peer.watch('failing', true)!
	view.poll()!
	peer.poll()!
	assert view.poll()! == '{}'
	baseline := h.state.faults.snapshot()
	assert baseline.hosts.len == 4
	bench := os.getenv('HASHISH_DEPLOYMENT_BENCH') == '1'
	n := if bench { 105 } else { 3 }
	for i in 1 .. n + 1 {
		h.inspect(publication_input(i.str()))!
		mut clock := time.new_stopwatch()
		assert view.call('apply', '{}')! == '{"seq":' + i.str() + '}'
		elapsed := clock.elapsed().nanoseconds()
		patch := source_body(view.poll()!)!
		clock.restart()
		assert view.poll()! == '{}'
		unchanged := clock.elapsed().nanoseconds()
		record := source_value(patch, 'lastApply')
		other := source_body(peer.poll()!)!
		assert source_value(other, 'lastApply') == record && 'failing' !in other.as_map()
		assert source_value(record, 'seq').int() == i
		steps := source_list(record, 'steps')
		assert steps.len == 3 && steps.map(source_list(it, 'hosts').len) == [1, 2, 1]
		assert h.state.faults.snapshot() == baseline
		if bench && i > 5 { println('deployment_ns ${elapsed} ${unchanged}') }
	}
	assert h.apply(h.inspect(publication_input(n.str()))!, '', '')! == n + 1
	no_change := source_value(source_body(view.poll()!)!, 'lastApply')
	assert source_list(no_change, 'steps').all(source_list(it, 'hosts').len == 0)
	assert h.state.faults.snapshot() == baseline
}
