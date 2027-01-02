module roomplugins

import hashish.internal.model
import json2
import os
import rand

@[heap]
struct LivePageOwner {
mut:
	grant i64 = 2
}

fn page_rollout_input(bytes string) string {
	return model.encode({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('billing')
			'root':     'local'
			'base':     false
			'approved': true
			'single':   false
			'manifest': '{"name":"team.billing","title":"Billing","version":"1","description":"Accounts"}'
			'facets':   json2.Any({
				'web': json2.Any(model.sha(bytes))
			})
		})])
		'problems': []json2.Any{}
	})
}

fn test_live_owner_page_reports_are_scoped_to_a_publication() ! {
	root := os.join_path(os.temp_dir(), 'deploy-page-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut owner := &LivePageOwner{}
	identity := model.sha('owner')
	h := plugin_deployment(root, 'checkout', identity, fn [owner] () i64 { return owner.grant }, fn (_ string) !string {
		return '{"failed":[]}'
	}, page_rollout_input('first'))!
	defer { h.close() }
	if _ := h.page_reporter('person', identity) {
		assert false
	}
	h.start_web()!
	if _ := h.page_reporter('person', model.sha('other')) {
		assert false
	}
	if _ := h.page_reporter('worker', identity) {
		assert false
	}
	panel := h.owner_panel()!
	defer { panel.close() }
	view := panel.hold('person', identity)!
	view.watch('failing', true)!
	view.poll()!
	reporter := h.page_reporter('person', identity)!
	text := '{"failed":[{"plugin":"billing","lines":["Load failed"]}]}'
	assert reporter.failed(text)! == 1
	changed := view.poll()!
	assert changed.contains('Load failed') && changed.contains('"hostKey":"web"')
	assert reporter.failed(text)! == 0
	assert view.poll()! == '{}'
	for bad in [text.replace('billing', 'unknown'), text.replace('Load failed', 'Bearer secret'),
		text.replace('"failed"', '"owner":true,"failed"'), text.replace('["Load failed"]', '[1]')] {
		if _ := reporter.failed(bad) {
			assert false
		}
	}
	assert view.poll()! == '{}'
	h.inspect(page_rollout_input('second'))!
	view.call('apply', '{}')!
	updated := view.poll()!
	assert updated.contains('"kind":"none"') && !updated.contains('Load failed')
	if _ := reporter.failed(text) {
		assert false
	}
	next := h.page_reporter('person', identity)!
	assert next.failed(text)! == 1
	seq := h.begin(h.inspect(page_rollout_input('third'))!, '', '')!
	if _ := h.page_reporter('person', identity) {
		assert false
	}
	if _ := next.failed(text) {
		assert false
	}
	for stage in deployment_stages { h.step(seq, stage)! }
	current := h.page_reporter('person', identity)!
	owner.grant++
	if _ := current.failed(text) {
		assert false
	}
	if _ := view.poll() {
		assert false
	}
}
