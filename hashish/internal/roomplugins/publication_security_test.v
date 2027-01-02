module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand
import time

@[heap]
struct ProductReviews {
	root string
mut:
	current        i64 = 7
	approvals      map[string]SourceReview
	revoke_on_read bool
}

fn product_reviews() !&ProductReviews {
	root := os.join_path(os.temp_dir(), 'vroom-registry-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return &ProductReviews{ root: root }
}

fn (mut p ProductReviews) register(dir string, name string, deps []string, required bool) !string {
	folder := os.join_path(p.root, dir)
	os.mkdir_all(folder, mode: 0o700)!
	text := model.encode({
		'name':        json2.Any(name)
		'title':       json2.Any(name)
		'description': json2.Any('A test plugin')
		'version':     json2.Any('0.1.0')
		'requires':    json2.Any(model.strings_any(deps))
	})
	os.write_file(os.join_path(folder, 'plugin.json'), text)!
	p.approvals['dir:' + folder] = SourceReview{dir, model.sha(text), '', required}
	return text
}

fn (p &ProductReviews) connect(product string, user string) !SourceHost {
	return source_host(p.root, product, model.sha(user), 100, fn [p] () i64 {
		return if p.revoke_on_read { i64(0) } else { p.current }
	}, fn () i64 { return 1000 }, fn [p] (request string, target string) !SourceReview {
		return p.approvals[request] or { return error('No approval') }
	})!
}

fn publication_action(h SourceHost, name string, args string) !json2.Any {
	return source_body(h.call(name, args)!)!
}

fn publication_add(h SourceHost, dir string) ! {
	outcome := publication_action(h, 'plugin-install', '{"kind":"source","source":"./' + dir + '","turnOn":[]}')!
	assert source_kind(outcome) == 'installed', model.encode(outcome)
}

fn test_publication_rereads_the_approved_bytes_and_requires_fresh_grants() ! {
	mut p := product_reviews()!
	defer { os.rmdir_all(p.root) or {} }
	before := p.register('candidate', 'team.source', [], false)!
	host := p.connect('checkout', 'one')!
	defer { host.close() }
	preview := publication_action(host, 'lookUp', '{"source":"./candidate"}')!
	assert source_kind(preview) == 'ready'
	assert !preview.as_map().keys().any(it in ['copy', 'review', 'against', 'required'])
	ticket := source_text(preview, 'ticket')
	p.register('candidate', 'team.different', [], false)!
	refused := publication_action(host, 'install', '{"ticket":"${ticket}","turnOn":[]}')!
	assert source_kind(refused) == 'refused'
	assert !os.exists(storage.private_sqlite_path(p.root, publication_path)!)
	// A changed file cannot approve itself or reuse the consumed ticket.
	os.write_file(os.join_path(p.root, 'candidate', 'plugin.json'), before)!
	again := publication_action(host, 'lookUp', '{"source":"./candidate"}')!
	assert source_kind(again) == 'refused'
	twice := publication_action(host, 'install', '{"ticket":"${ticket}","turnOn":[]}')!
	assert source_kind(twice) == 'refused'
	p.register('candidate', 'team.source', [], false)!
	p.current++
	if _ := host.call('add', '{"source":"./candidate","turnOn":[]}') {
		assert false
	}
	fresh := p.connect('checkout', 'one')!
	defer { fresh.close() }
	publication_add(fresh, 'candidate')!
	p.revoke_on_read = true
	if _ := fresh.status() {
		assert false
	}
	p.revoke_on_read = false
	if _ := fresh.status() {
		assert false
	}
}

fn test_required_dependencies_other_products_stale_writes_and_bad_store() ! {
	mut p := product_reviews()!
	defer { os.rmdir_all(p.root) or {} }
	p.register('protected', 'team.required', ['team.base'], true)!
	p.register('base', 'team.base', [], false)!
	one := p.connect('checkout', 'one')!
	defer { one.close() }
	other := p.connect('checkout', 'two')!
	defer { other.close() }
	third := p.connect('billing', 'one')!
	defer { third.close() }
	outcome := publication_action(one, 'add', '{"source":"./protected","turnOn":[]}')!
	assert source_kind(outcome) == 'refused'
	publication_add(one, 'base')!
	publication_add(one, 'protected')!
	stale := other.host.state
	assert stale.revision == 0
	mut raw := other.host
	if _ := raw.commit_snapshot([], 1) {
		assert false
	}
	next := other.status()!
	assert next.contains('"team.required":true') && next.contains('"team.base":true')
	third_view := third.status()!
	assert !third_view.contains('team.')
	for name in ['team.base', 'team.required'] {
		stop := publication_action(other, 'switch', '{"plugins":["${name}"],"on":false}')!
		assert source_kind(stop) == 'refused'
	}
	for dir in ['protected', 'base'] {
		remove := publication_action(one, 'plugin-remove', '{"source":"./${dir}"}')!
		assert source_flag(remove, 'failed')
	}
	assert other.status()! == next
	third.close()
	one.close()
	other.close()
	path := storage.private_sqlite_path(p.root, publication_path)!
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
	os.write_file(path, 'broken store')!
	if _ := p.connect('checkout', 'two') {
		assert false
	}
	assert os.read_file(path)! == 'broken store'
}

fn test_required_plugin_cannot_be_replaced_by_a_different_name() ! {
	prior := PublicationItem{ key: 'dir:/plugins/core', request: 'dir:/plugins/core', required: true, name: 'team.core', revision: 1, digest: 'review' }
	state := PublicationSnapshot{1, [prior]}
	staged := source_body('{"source":"dir:/plugins/core","request":"dir:/plugins/core","review":"review","required":true,"against":{"revision":1},"offered":[]}')!
	assert state.accepts(prior, staged, false)
	assert !state.accepts(PublicationItem{ ...prior, name: 'team.renamed' }, staged, false)
}

fn test_source_claim_collisions_are_resolved_over_the_complete_batch() {
	a := PublicationItem{ key: 'a', name: 'team.a' }
	b := PublicationItem{ key: 'b', name: 'team.b' }
	c := PublicationItem{ key: 'c', name: 'team.c' }
	d := PublicationItem{ key: 'd', name: 'team.d' }
	state := PublicationSnapshot{1, [a, b, c, d]}
	ab := PublicationItem{ ...a, name: b.name }
	bc := PublicationItem{ ...b, name: c.name }
	cd := PublicationItem{ ...c, name: d.name }
	da := PublicationItem{ ...d, name: a.name }
	assert state.conflicts([ab, bc, cd, da]).len == 0
	assert state.conflicts([da, cd, bc, ab]).len == 0
	// d keeps its name. c, then b, then a must keep theirs too.
	assert state.conflicts([ab, bc, cd]).len == 3
	assert state.conflicts([cd, bc, ab]).len == 3
	assert state.conflicts([PublicationItem{ ...a, name: 'team.new' },
		PublicationItem{ ...b, name: 'team.new' }]).len == 2
}

fn test_publication_paths_and_control_fields_are_not_authority() ! {
	mut p := product_reviews()!
	defer { os.rmdir_all(p.root) or {} }
	p.register('base', 'team.base', [], false)!
	host := p.connect('checkout', 'one')!
	defer { host.close() }
	for raw in ['{"source":"../base"}', '{"source":"git:https://user:key@forge.test/owner/repo"}',
		'{"source":"./base","base":"../outside"}', '{"source":"./.hashstack"}'] {
		out := publication_action(host, 'lookUp', raw)!
		assert source_kind(out) == 'refused', raw
	}
	for action in ['review', 'approve', 'publish', 'settle', 'create', 'plugin-new'] {
		if _ := host.call(action, '{}') {
			assert false
		}
	}
	for raw in ['{"kind":"source","source":"./base","turnOn":[],"review":"forged"}',
		'{"kind":"source","source":"./base","source":"./copied","turnOn":[]}',
		'{"kind":"other","source":"./base","turnOn":[]}'] {
		if _ := host.call('plugin-install', raw) {
			assert false
		}
	}
	$if !windows {
		os.symlink(os.join_path(p.root, 'base'), os.join_path(p.root, 'alias'))!
		p.approvals['dir:' + os.join_path(p.root, 'alias')] = SourceReview{ ...p.approvals['dir:' + os.join_path(p.root, 'base')]!, folder: 'alias' }
		out := publication_action(host, 'lookUp', '{"source":"./alias"}')!
		assert source_kind(out) == 'refused'
	}
	// Approval of a digest must not persist arbitrary extra fields.
	text := p.register('extra', 'team.extra', [], false)!.replace('{"', '{"token":"ignored","')
	path := os.join_path(p.root, 'extra')
	os.write_file(os.join_path(path, 'plugin.json'), text)!
	p.approvals['dir:' + path] = SourceReview{'extra', model.sha(text), '', false}
	result := publication_action(host, 'add', '{"source":"./extra","turnOn":[]}')!
	assert source_kind(result) == 'refused'
	assert !os.exists(storage.private_sqlite_path(p.root, publication_path)!)
}

fn test_publication_samples() ! {
	if os.getenv('HASHISH_PUBLICATION_BENCH') != '1' { return }
	mut p := product_reviews()!
	defer { os.rmdir_all(p.root) or {} }
	host := p.connect('checkout', 'one')!
	defer { host.close() }
	for i in 0 .. 12 {
		p.register('p-${i}', 'team.p-${i}', [], false)!
		publication_add(host, 'p-${i}')!
	}
	for i in 0 .. 105 {
		mut watch := time.new_stopwatch()
		status := host.status()!
		read := watch.elapsed().nanoseconds()
		assert status.contains('team.p-11')
		on := i % 2 == 1
		watch.restart()
		answer := host.call('switch', '{"plugins":["team.p-1"],"on":${on}}')!
		saved := watch.elapsed().nanoseconds()
		assert answer.contains('delivered')
		if i >= 5 { println('publication_ns ${read} ${saved}') }
	}
}
