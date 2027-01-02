module roomplugins

import hashish.internal.model
import json2
import os
import rand

@[heap]
struct CatalogHarness {
	root string
mut:
	grant     i64 = 7
	approvals map[string]SourceReview
}

fn (mut h CatalogHarness) server(user string) !SourceHost {
	return source_host(h.root, 'billing', model.sha(user), 30, fn [h] () i64 { return h.grant }, fn () i64 {
		return 100
	},
		fn [h] (request string, _ string) !SourceReview {
			return h.approvals[request] or { return error('unknown') }
		})!
}

fn (mut h CatalogHarness) add(host SourceHost, name string, needs []string, required bool) ! {
	dir := os.join_path(h.root, name)
	os.mkdir(dir, mode: 0o700)!
	text := model.encode({
		'name':        json2.Any('product.' + name)
		'title':       name
		'version':     '1.0.0'
		'description': 'A reviewed plugin'
		'requires':    model.strings_any(needs)
	})
	os.write_file(os.join_path(dir, 'plugin.json'), text)!
	os.write_file(os.join_path(dir, 'README.md'), 'private')!
	h.approvals['dir:' + dir] = SourceReview{name, model.sha(text), '', required}
	answer := source_body(host.call('add', '{"source":"./${name}","turnOn":[]}')!)!
	assert source_kind(answer) == 'installed'
}

fn test_catalog_differs_from_activation_and_limits_unauthorized_changes() ! {
	dir := os.join_path(os.temp_dir(), 'vroom-changes-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	mut h := &CatalogHarness{ root: dir }
	server := h.server('one')!
	defer { server.close() }
	h.add(server, 'base', [], false)!
	h.add(server, 'review', ['product.base'], false)!
	h.add(server, 'scope', [], false)!
	h.add(server, 'policy', ['product.scope'], true)!
	panel := server.owner_panel()!
	defer { panel.close() }
	if _ := panel.hold('person', model.sha('two')) {
		assert false
	}
	owner := panel.hold('person', model.sha('one'))!
	owner.watch('plugins', true)!
	start := owner.poll()!
	assert !start.contains(dir) && !start.contains('private')
	first := source_list(source_value(source_body(start)!, 'plugins'), 'rows')[0]
	request := model.encode({
		'root':   source_value(first, 'root')
		'plugin': source_value(first, 'plugin')
		'file':   json2.Any({
			'kind': json2.Any('readme')
		})
	})
	if _ := owner.call('file', request) {
		assert false
	}
	for name in ['product.policy', 'product.scope', 'product.unknown'] {
		reply := source_body(owner.call('switch', '{"plugins":["${name}"],"on":false,"others":"leave"}')!)!
		assert source_kind(reply) == 'refused'
	}
	for args in ['{"plugins":["product.review","product.review"],"on":false}',
		'{"plugins":["product.scope"],"on":false,"others":"agree"}',
		'{"plugins":["product.review"],"on":false,"revision":1}',
		'{"plugins":["product.review"],"on":false,"on":true}'] {
		if _ := owner.call('switch', args) {
			assert false
		}
	}
	refused := source_body(owner.call('switch', '{"plugins":["product.base"],"on":false}')!)!
	assert source_kind(refused) == 'refused'
	assert source_kind(source_list(refused, 'refusals')[0]) == 'also'
	assert owner.poll()! == '{}'
	stale := server.host.state.revision
	other := h.server('two')!
	defer { other.close() }
	second := other.owner_panel()!
	defer { second.close() }
	writer := second.hold('person', model.sha('two'))!
	reply := source_body(writer.call('switch', '{"plugins":["product.review","product.base"],"on":false}')!)!
	assert source_kind(reply) == 'owed'
	assert source_list(reply, 'states').len == 2
	for state in source_list(reply, 'states') {
		assert source_text(state, 'state') == 'off'
	}
	if _ := server.panel_operation('switch', '{"plugins":["product.review"],"on":true,"revision":${stale}}', h.grant) {
		assert false
	}
	more := source_body(owner.poll()!)!
	assert 'plugins' in more.as_map()
	assert source_value(more, 'toApply').int() == 2
	one := source_body(owner.call('switch', '{"plugins":["product.review"],"on":true}')!)!
	assert source_kind(one) == 'refused'
	assert source_kind(source_list(one, 'refusals')[0]) == 'also'
	reopened := h.server('one')!
	defer { reopened.close() }
	catalog_state := reopened.status()!
	assert catalog_state.contains('"product.base":false') && catalog_state.contains('"product.review":false')
	h.grant++
	if _ := owner.poll() {
		assert false
	}
	if _ := writer.call('switch', '{"plugins":["product.review"],"on":true,"others":"leave"}') {
		assert false
	}
}

fn test_registry_filter_keeps_unrelated_missing_providers_and_rejects_forged_owners() ! {
	head := '{"revision":1,"supervised":false,"discovery":{"plugins":['
	board := '{"root":"app","plugin":"board","manifest":{"name":"team.board","requires":[]},"switch":{"kind":"free","on":false},"verdict":{"kind":"chosen"},"provides":["team.board.cards"]}'
	pins := '{"root":"app","plugin":"pins","manifest":{"name":"team.pins","requires":[]},"switch":{"kind":"free","on":true},"verdict":{"kind":"chosen"},"commands":["pin"],"contributes":["team.board.cards","team.missing.notes"]}'
	body := head + board + ',' + pins + ']}}'
	snapshot := panel_view(body)!
	proposed := snapshot.bindings()!
	assert source_list(proposed, 'errors').len == 1
	assert model.encode(proposed).contains('team.missing.notes') && !model.encode(proposed).contains('team.board.cards')
	forged := panel_view(body.replace('team.board.cards', 'team.pins.cards'))!
	if _ := forged.bindings() {
		assert false
	}
	if _ := panel_view(head + board + ',' + board + ']}}') {
		assert false
	}
}
