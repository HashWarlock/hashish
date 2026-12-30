module engine

import hashish.internal.auth { Identity }
import hashish.internal.canvas
import hashish.internal.catalog { init_catalog }
import hashish.internal.model { encode, field, parse_json, pretty, sha, str_field, strings_any }
import hashish.internal.roomplugins
import hashish.internal.storage { local, read_object, write_new }
import json2
import os
import rand
import time

fn page_test_user() !Identity {
	return Identity{'https://example.invalid', 'page-reader'}
}

fn page_test_source(root string, product string) !MapSource {
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
		'id':   product
		'name': product.capitalize()
	})!
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	policy['productId'] = product
	mut agents := field(policy, 'agents').as_map().clone()
	agents['viewer'] = strings_any(['map_view'])
	agents['readonly'] = strings_any(['map_view', 'vroom_read'])
	policy['agents'] = agents
	user := page_test_user()!.principal()!
	policy['principals'] = json2.Any({
		user: json2.Any({
			'agents': json2.Any(strings_any(['mapper', 'viewer', 'readonly']))
			'audit':  false
		})
	})
	write_new(local(root, 'harness.json')!, pretty(policy))!
	h := load_harness(root, '')!
	return map_source(root, Host{ actor: 'mapper', approval: h.broker.pin, identify: page_test_user })!
}

fn page_test_manifest(version string) string {
	return encode({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('release')
			'root':     'local'
			'base':     false
			'approved': true
			'single':   false
			'manifest': '{"name":"team.release","title":"Release","version":"1","description":"Release reviews"}'
			'facets':   json2.Any({
				'web': json2.Any(sha(version))
			})
		})])
		'problems': []json2.Any{}
	})
}

fn page_test_deployment(source MapSource) !roomplugins.PluginDeployment {
	h := roomplugins.plugin_deployment(source.root, source.product, source.host.user, fn () i64 {
		return 1
	},
		fn (_ string) !string { return '{"failed":[]}' }, page_test_manifest('review'))!
	h.start_web()!
	return h
}

fn page_test_controls() roomplugins.PageControls {
	return roomplugins.PageControls{
		authorize:  fn (action string) i64 {
			if action == 'save' { return 1 }
			return 0
		}
		render:     fn (state string) !roomplugins.PageForm {
			saved := if state == '' { map[string]json2.Any{} } else { parse_json(state)!.as_map() }
			decision := if state == '' { 'Review' } else { str_field(saved, 'decision') }
			note := str_field(saved, 'note')
			return roomplugins.PageForm{
				legend:  'Review release'
				summary: if state == '' { 'No review saved' } else { decision + ' · ' + note }
				fields:  [
					roomplugins.PageField{
						key:     'decision'
						label:   'Decision'
						kind:    'select'
						options: [
							'Review',
							'Approve',
							'Hold',
						]
						value:   decision
					},
					roomplugins.PageField{ key: 'note', label: 'Review note', value: note, required: true },
					roomplugins.PageField{
						key:      'checked'
						label:    'I checked the release'
						kind:     'checkbox'
						value:    if state == '' {
							'false'
						} else {
							'true'
						}
						required: true
					},
				]
				buttons: [
					roomplugins.PageButton{ key: 'save', label: 'Save review' },
					roomplugins.PageButton{ key: 'publish', label: 'Publish release' },
				]
			}
		}
		transition: fn (_ string, action string, fields map[string]string) !string {
			if action != 'save' { return error('Invalid action') }
			return json2.encode(fields)
		}
	}
}

fn page_test_mount(h roomplugins.PluginDeployment, source MapSource, control string) !roomplugins.ProductPage {
	return h.mount_page(source.product, source.host.user, fn () i64 { return 1 }, fn [control] (script roomplugins.PageScript) i64 {
		if control != '' && os.is_file(os.join_path(control, 'revoke')) { return 0 }
		if script.plugin != 'release' || script.digest !in [sha('review'), sha('broken'), sha('ready')] {
			return 0
		}
		return 1
	}, fn (script roomplugins.PageScript) roomplugins.ComponentLoad {
		if script.digest == sha('broken') {
			return roomplugins.ComponentLoad{ failed: ['Internal setup failure'] }
		}
		title := if script.digest == sha('ready') { 'Approved' } else { 'Under review' }
		return roomplugins.ComponentLoad{
			component: roomplugins.PageComponent{
				controls: page_test_controls()
				view:     fn [title] () !roomplugins.ComponentView {
					return roomplugins.ComponentView{title, ['Gateway <release> & API']}
				}
				close:    fn () {}
			}
		}
	})!
}

fn test_portfolio_limits_page_output_to_its_exact_product_and_rejects_role_loss() ! {
	root := os.join_path(os.temp_dir(), 'vroom-product-map-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	first := page_test_source(os.join_path(root, 'dispatch'), 'dispatch')!
	second := page_test_source(os.join_path(root, 'returns'), 'returns')!
	h := page_test_deployment(first)!
	defer { h.close() }
	page := page_test_mount(h, first, '')!
	session := MapSession{[first, second]}
	if _ := bind_map_pages(MapSession{[second]}, session, [page]) {
		assert false
	}
	if _ := bind_map_pages(session, session, [page, page]) {
		assert false
	}
	app := bind_map_pages(session, session, [page])!
	defer { app.close() }
	read := parse_json('{"tool":"map.view","args":{}}')!.as_map()
	if _ := app.handle(parse_json('{"tool":"map.view","args":{"unknown":true}}')!.as_map()) {
		assert false
	}
	result := field(app.handle(read)!.as_map(), 'products').as_array()
	assert result.len == 2
	assert str_field(result[0].as_map(), 'id') == first.product
	parts := field(result[0].as_map(), 'pageComponents').as_array()
	assert parts.len == 1
	assert str_field(parts.first().as_map(), 'title') == 'Under review'
	assert !encode(result[0]).contains(sha('review'))
	assert 'pageComponents' !in result[1].as_map()
	// A portfolio can include a map-only product next to a readable one.
	// Losing access to one mount must leave the other usable.
	other := page_test_deployment(second)!
	defer { other.close() }
	sibling := page_test_mount(other, second, '')!
	limited := MapSession{[
		map_source(first.root, Host{ ...first.host, actor: 'viewer' })!,
		second,
	]}
	restricted := bind_map_pages(limited, limited, [page, sibling])!
	defer { restricted.close() }
	for _ in 0 .. 2 {
		cards := field(restricted.handle(read)!.as_map(), 'products').as_array()
		assert 'pageComponents' !in cards[0].as_map()
		assert encode(cards[1]).contains('Under review')
	}
	if _ := page.refresh() {
		assert false
	}
}

fn test_portfolio_checks_group_access_on_secondary_and_recovers_the_saved_tree() ! {
	root := os.join_path(os.temp_dir(), 'vroom-tab-map-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	first := page_test_source(os.join_path(root, 'dispatch'), 'dispatch')!
	second := page_test_source(os.join_path(root, 'returns'), 'returns')!
	device := roomplugins.device_policy('')!
	path := os.join_path(root, 'settings.json')
	write_new(path, '{"plugins":{"off":["pi.layout"]}}')!
	off := device.switches(path)!
	on := device.switches('')!
	controls := roomplugins.settings(on)
	unrestricted := MapSession{[first]}
	secondary := MapSession{[second]}.configured(controls)
	session := MapSession{[first, secondary.sources[0]]}
	view := parse_json('{"tool":"map.view","args":{}}')!.as_map()
	read := parse_json('{"tool":"dashboard.read","args":{"view":"panes"}}')!.as_map()
	save := parse_json('{"tool":"dashboard.save","args":{"view":"panes","revision":0,"edit":{"kind":"seed","tabs":["product:dispatch","product:returns"]}}}')!.as_map()
	edit := parse_json('{"tool":"dashboard.save","args":{"view":"panes","revision":1,"edit":{"kind":"focus","pane":"product:returns"}}}')!.as_map()
	saved := session.handle(save)!
	assert controls.replace(off, true)
	cards := field(session.handle(view)!.as_map(), 'products').as_array()
	assert 'tabsDisabled' !in cards[0].as_map()
	assert field(cards[1].as_map(), 'tabsDisabled') == json2.Any(true)
	for denied in [read, edit] {
		if _ := session.handle(denied) {
			assert false
		}
	}
	assert !encode(unrestricted.handle(read)!).contains('product:returns')
	assert controls.replace(on, true)
	assert encode(session.handle(read)!) == encode(saved)
	assert field(session.handle(edit)!.as_map(), 'revision').int() == 2
}

// Only the opt-in Playwright test starts a listener. The private driver
// directory is outside the catalog. No browser route can trigger an apply.
fn test_live_product_page_server() ! {
	if os.getenv('HASHISH_PRODUCT_PAGE_LIVE') != '1' { return }
	dir := os.getenv('HASHISH_PRODUCT_PAGE_CONTROL')
	assert os.is_abs_path(dir) && os.is_dir(dir) && !os.is_link(dir)
	root := os.join_path(os.temp_dir(), 'vroom-product-live-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	source := page_test_source(root, 'dispatch')!
	h := page_test_deployment(source)!
	defer { h.close() }
	page := page_test_mount(h, source, dir)!
	device := roomplugins.device_policy('')!
	on := device.switches('')!
	file := os.join_path(dir, 'tabs.json')
	write_new(file, '{"plugins":{"off":["pi.layout"]}}')!
	off := device.switches(file)!
	assert !off.grouped_panes(true) && on.grouped_panes(true)
	settings := roomplugins.settings(on)
	session := MapSession{[source]}.configured(settings)
	start := time.now()
	mut stage := 0
	control := canvas.Lifecycle{
		ready: fn (port int, key string) ! {
			println('http://127.0.0.1:${port}/#${key}')
			flush_stdout()
		}
		poll:  fn [dir, h, start, settings, off, on, mut stage] () !bool {
			if os.is_file(os.join_path(dir, 'stop')) { return false }
			if time.since(start) > 3 * time.minute { return error('Test driver timed out') }
			for i, version in ['broken', 'ready'] {
				if stage != i || !os.is_file(os.join_path(dir, version)) { continue }
				h.apply(h.inspect(page_test_manifest(version))!, '', '')!
				stage++
				println('applied ' + version)
				flush_stdout()
			}
			for i, version in ['disable-tabs', 'enable-tabs'] {
				if stage != i + 2 || !os.is_file(os.join_path(dir, version)) { continue }
				assert settings.replace(if i == 0 { off } else { on }, true)
				stage++
				println('applied ' + version)
				flush_stdout()
			}
			if stage == 1 && h.snapshot()!.contains('Internal setup failure') {
				if !os.exists(os.join_path(dir, 'reported')) {
					write_new(os.join_path(dir, 'reported'), 'yes')!
				}
			}
			return true
		}
	}
	serve_product_pages(session, session, [page], control)!
	if _ := page.refresh() {
		assert false
	}
}

fn test_product_control_requires_bound_person_and_current_write_grant() ! {
	root := os.join_path(os.temp_dir(), 'vroom-review-map-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	first := page_test_source(os.join_path(root, 'dispatch'), 'dispatch')!
	h := page_test_deployment(first)!
	defer { h.close() }
	mount := page_test_mount(h, first, '')!
	session := MapSession{[first]}
	app := bind_map_pages(session, session, [mount])!
	defer { app.close() }
	read := parse_json('{"tool":"map.view","args":{}}')!.as_map()
	card := field(app.handle(read)!.as_map(), 'products').as_array().first()
	item := field(card.as_map(), 'pageComponents').as_array().first()
	form := field(item.as_map(), 'form')
	assert !encode(form).contains('Publish release')
	handle := str_field(form.as_map(), 'handle')
	assert handle.len == 48
	save := parse_json('{"tool":"page.submit","product":"dispatch","args":{"handle":"HANDLE","action":"save","fields":{"decision":"Approve","note":"Ready","checked":"true"}}}'.replace('HANDLE', handle))!.as_map()
	for raw in [encode(save).replace('dispatch', 'payments'),
		encode(save).replace('"save"', '"publish"'),
		encode(save).replace('"args":', '"user":"other","args":')] {
		if _ := app.handle(parse_json(raw)!.as_map()) {
			assert false
		}
	}
	viewer := map_source(first.root, Host{ ...first.host, actor: 'readonly' })!
	restricted := MapSession{[viewer]}
	limited := bind_map_pages(restricted, restricted, [mount])!
	if _ := limited.handle(save) {
		assert false
	}
	assert app.handle(save)! == json2.Any(true)
	if _ := app.handle(save) {
		assert false
	}
	edited := field(app.handle(read)!.as_map(), 'products').as_array().first()
	assert encode(field(edited.as_map(), 'pageComponents')).contains('Approve · Ready')
	plain := field(limited.handle(read)!.as_map(), 'products').as_array().first()
	components := field(plain.as_map(), 'pageComponents').as_array()
	assert components.len == 1 && 'form' !in components.first().as_map()
	assert !encode(plain).contains('Approve · Ready')
	println('PASS read-only product view and independent broker check for submissions')
}
