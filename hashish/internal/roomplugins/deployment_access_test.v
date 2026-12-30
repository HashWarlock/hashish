module roomplugins

import hashish.internal.model
import json2
import os
import rand

@[heap]
struct DeploymentOwner {
	root string
mut:
	grant i64 = 1
	mode  string
	jobs  []string
}

fn access_plan(name string, bytes string) string {
	manifest := model.encode({
		'name':        json2.Any(name)
		'version':     '1'
		'title':       'Billing'
		'description': 'Private plan'
	})
	return model.encode({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('review')
			'root':     'catalog'
			'approved': true
			'base':     false
			'single':   false
			'manifest': manifest
			'facets':   json2.Any({
				'server': json2.Any(model.sha(bytes))
			})
		})])
		'problems': []json2.Any{}
	})
}

fn (mut d DeploymentOwner) open(plan string) !PluginDeployment {
	return plugin_deployment(d.root, 'product', model.sha('owner'), fn [d] () i64 { return d.grant }, fn [mut d] (message string) !string {
		d.jobs << message
		match d.mode {
			'lost' { return error('private diagnostic') }
			'revoke' { d.grant++ }
			'bad' { return '{"failed":[{"plugin":"unrelated","lines":["error"]}]}' }
			'extra' { return '{"username":"root","failed":[]}' }
			'secret' { return '{"failed":[{"plugin":"review","lines":["Bearer secret"]}]}' }
			'invalid' { return '{"failed":"unreadable"}' }
			'duplicate' { return '{"failed":[],"failed":[]}' }
			else {}
		}
		return '{"failed":[]}'
	}, plan)!
}

fn test_deployment_authenticates_owner_and_validates_reviews() ! {
	dir := os.join_path(os.temp_dir(), 'deploy-access-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	mut d := &DeploymentOwner{ root: dir }
	ok := access_plan('team.review', 'first')
	d.grant = 0
	if _ := d.open(ok) {
		assert false
	}
	d.grant = 1
	for invalid in [ok.replace('catalog', ''), ok.replace('"plugin":"review"', '"plugin":"../review"'),
		ok.replace('"approved":true', '"approved":true,"approved":false'),
		ok.replace('sha256:', 'bad:'), ok.replace('"server"', '"other"'),
		ok.replace('"base":false', '"base":"false"'), ok.replace('"root":', '"lease":'),
		'{"plugins":[null],"problems":[]}', '{"plugins":[],"problems":[],"owner":true}'] {
		if _ := d.open(invalid) {
			assert false, invalid
		}
	}
	assert d.jobs.len == 0 && !os.exists(os.join_path(dir, deployment_file))
	for blocked in [ok.replace('"approved":true', '"approved":false'),
		access_plan('pi.control', 'bad')] {
		refused := d.open(blocked)!
		assert refused.snapshot()!.contains('plugin not approved')
		assert d.jobs.len == 0
		refused.close()
	}
	h := d.open(ok)!
	defer { h.close() }
	assert d.jobs.len == 1
	panel := h.owner_panel()!
	defer { panel.close() }
	for identity in ['guest', 'other'] {
		if _ := panel.hold('person', model.sha(identity)) {
			assert false
		}
	}
	if _ := panel.hold('worker', model.sha('owner')) {
		assert false
	}
	view := panel.hold('person', model.sha('owner'))!
	if _ := view.call('recheck', '{}') {
		assert false
	}
	if _ := view.call('recheck', '{"plugin":"review","root":"catalog","approved":true}') {
		assert false
	}
	if _ := h.begin(1, 'review', 'catalog') {
		assert false
	}
	next := h.inspect(access_plan('team.review', 'new'))!
	if _ := h.begin(next - 1, '', '') {
		assert false
	}
	d.grant++
	if _ := h.begin(next, '', '') {
		assert false
	}
	if _ := h.snapshot() {
		assert false
	}
	if _ := view.poll() {
		assert false
	}
	if _ := h.start_worker('session') {
		assert false
	}
	assert d.jobs.len == 1
}

fn test_lost_or_untrusted_deployment_reply_leaves_interruption() ! {
	for mode in ['lost', 'revoke', 'bad', 'extra', 'secret', 'invalid', 'duplicate'] {
		root := os.join_path(os.temp_dir(), 'deploy-response-' + rand.uuid_v4())
		os.mkdir(root, mode: 0o700)!
		defer { os.rmdir_all(root) or {} }
		mut d := &DeploymentOwner{ root: root }
		initial := access_plan('team.review', 'initial')
		h := d.open(initial)!
		rev := h.inspect(access_plan('team.review', 'new'))!
		d.mode = mode
		if _ := h.apply(rev, '', '') {
			assert false, mode
		} else {
			assert err.msg() == owner_unavailable
		}
		assert d.jobs.len == 2
		if _ := h.step(1, 'server') {
			assert false
		}
		if _ := h.snapshot() {
			assert false
		}
		d.mode = ''
		reload := d.open(initial)!
		defer { reload.close() }
		assert d.jobs.len == 3
		recovered := reload.snapshot()!
		assert recovered.contains('Interrupted before confirmation') && !recovered.contains('secret') && !recovered.contains('private diagnostic')
		assert reload.apply(1, '', '')! == 2
		assert d.jobs.len == 3
	}
}

fn test_edit_during_apply_is_not_part_of_recorded_target() ! {
	root := os.join_path(os.temp_dir(), 'deploy-freeze-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut d := &DeploymentOwner{ root: root }
	h := d.open(access_plan('team.review', 'first'))!
	defer { h.close() }
	rev := h.inspect(access_plan('team.review', 'second'))!
	ticket := h.begin(rev, '', '')!
	third := access_plan('team.review', 'third')
	h.inspect(third)!
	for stage in deployment_stages { h.step(ticket, stage)! }
	assert d.jobs.len == 2 && d.jobs[1].contains(model.sha('second'))
	assert h.snapshot()!.contains('"dirty":["review"]')
	assert h.apply(h.inspect(third)!, '', '')! == 2
	assert d.jobs.len == 3 && d.jobs[2].contains(model.sha('third'))
	assert h.snapshot()!.contains('"dirty":[]')
}
