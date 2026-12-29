module main

import encoding.base64
import hashish.testing
import json2
import os
import time

const choice_exports = ['preference_change', 'preference_pick', 'preference_answer']

// As in scripts/build-vroom-canvas.v, the pinned Wasm backend accepts
// the production bodies but cannot parse their postconditions.
fn choice_source(entry string, inputs map[string]string) !string {
	contract := inputs['decisions/preference_choice.v']!
	mut code := entry
	mut skipping := false
	for line in contract.replace('\r\n', '\n').all_after('\n').split('\n') {
		if line in ['\trequires', '\tensures'] { skipping = true }
		if line == '{' { skipping = false }
		if !skipping { code += '\n' + line }
	}
	assert !skipping
	return code + '\nfn main() {}\n'
}

// The test adapter supplies its own private temporary directory and
// cleans it on every exit. Create a fresh child before writing fixtures.
fn build_choice_fixture(tmp string) ! {
	root := os.join_path(tmp, 'preference-test')
	os.mkdir(root, mode: 0o700)!
	plugin := os.join_path(root, 'preferences')
	os.mkdir(plugin, mode: 0o700)!
	os.write_file(os.join_path(plugin, 'plugin.json'), '{"name":"ext.preferences","description":"Synthetic personal preference","title":"Preferences","version":"1"}')!
	os.write_file(os.join_path(plugin, 'web.v'), 'module main\n')!
	os.mkdir(os.join_path(root, 'decisions'), mode: 0o700)!
	source := $embed_file('@VMODROOT/hashish/internal/contracts/preference_choice.v').to_string()
	decision := os.join_path(root, 'decisions', 'preference_choice.v')
	os.write_file(decision, source)!
	options := testing.FacetOptions{
		generators: [testing.FacetGenerator{
			folder: 'preferences'
			kind: 'web'
			sources: ['decisions/preference_choice.v']
			generate: choice_source
		}]
	}
	inputs := testing.facet_inputs(root, 'preferences', .standalone, options)!
	assert inputs.len == 1
	approved := inputs.first()
	assert approved.kind == 'web' && approved.name == 'ext.preferences'
	permit := fn [approved] (access testing.FacetAccess) i64 {
		if access.input != approved || access.members != choice_exports
			|| access.operation !in ['compile', 'publish', 'web'] {
			return 0
		}
		return time.now().unix() + 180
	}
	loader := testing.compiled_facets(root, 'preferences', .standalone, [
		testing.FacetBuild{ input: approved, exports: choice_exports },
	], permit, options)!
	defer { loader.close() }
	timer := time.new_stopwatch()
	web := loader.web_facet(approved.folder)!
	compile_us := timer.elapsed().microseconds()
	again := time.new_stopwatch()
	cached := loader.web_facet(approved.folder)!
	cache_us := again.elapsed().microseconds()
	assert web.digest == cached.digest && web.bytes == cached.bytes
	// Even a change solely to a stripped postcondition voids approval.
	altered := source.replace('result >= 0', 'result > 0')
	assert source != altered
	os.write_file(decision, altered)!
	assert loader.changed_inputs()! == ['decisions/preference_choice.v']
	if _ := loader.web_facet(approved.folder) { return error('Reused a changed source') }
	os.write_file(decision, source)!
	assert loader.web_facet(approved.folder)!.bytes == web.bytes
	loader.close_checked()!
	println(json2.encode({
		'wasm':       base64.encode(web.bytes)
		'digest':     web.digest
		'compile_us': compile_us.str()
		'cache_us':   cache_us.str()
	}))
}

fn choice_click(page testing.Browser, selector string, touch bool) ! {
	if touch {
		page.tap(selector)!
	} else {
		page.click(selector)!
	}
}

fn replay_choice(page testing.Browser, touch bool) ! {
	source := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preference-choice.json').to_string()
	pin := json2.decode[map[string]json2.Any](source)!
	assert pin['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	traces := pin['traces']!.as_array()
	assert traces.len == 6
	mut count := 0
	for i, entry in traces {
		trace := entry.as_map()
		page.open('/w/choice/' + i.str())!
		page.ready('#action0')!
		initial := trace['initial']!
		selection := if initial is json2.Null { 'Select a value' } else { initial.str() }
		assert page.text('#selection')! == selection
		for n, step in trace['steps']!.as_array() {
			item := step.as_map()
			choice_click(page, '#action' + n.str(), touch)!
			assert page.text('#pending')! == item['pending']!.int().str()
			assert page.text('#refusal')! == item['refusal']!.str()
			assert page.text('#selection')! == selection
			if item['op']!.str() == 'pick' {
				assert page.text('#issued')! == item['id']!.int().str()
			}
			count++
		}
	}
	assert count == 25
	// An accepted choice followed by a refusal. After a reload a stale
	// completion has no outstanding ticket and must leave the row alone.
	assert page.text('#refusal')! == 'Unavailable'
	assert page.accessibility()!.any(it.role == 'alert')
	page.navigate('reload')!
	page.ready('#action3')!
	choice_click(page, '#action3', touch)!
	assert page.text('#pending')! == '0' && page.text('#refusal')! == ''
	assert page.text('#selection')! == 'Select a value'
	choice_click(page, '#action0', touch)!
	assert page.text('#pending')! == '1' && page.text('#issued')! == '1'
	page.screenshot()!
}

fn run_choices(tmp string) ! {
	build_choice_fixture(tmp)!
	cases := testing.new_case_waits('preference-choice')
	defer { cases.end(false) }
	for touch in [false, true] {
		diagnostics := testing.new_page_errors(false, '')
		view := if touch {
			testing.Viewport{ width: 390, height: 844, phone: true, dark: true }
		} else {
			testing.Viewport{}
		}
		page := testing.start_browser(cases, diagnostics, view, dispatch)!
		defer { page.close() or {} }
		replay_choice(page, touch)!
		page.close()!
		assert diagnostics.errors() == [] && diagnostics.warnings() == []
	}
}
