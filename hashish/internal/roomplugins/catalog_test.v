module roomplugins

import hashish.internal.model { field, str_field }
import json2
import os
import rand

struct PinCase {
	plan   Plan
	result Preview
}

struct Fixtures {
	revision       string
	default_states []State
	cases          []PinCase
}

fn test_bundled_manifests_and_previews_match_pinned_roam() ! {
	catalog := bundled()!
	fixtures := json2.decode[Fixtures]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-plugins.json').to_string(),
		strict: true
	)!
	assert catalog.revision == fixtures.revision
	assert catalog.plugins.len == 44
	assert catalog.base.len == 6
	assert fixtures.default_states.len == catalog.plugins.len
	assert fixtures.cases.len == 108
	mut known := map[string]bool{}
	for p in catalog.plugins {
		assert bundled_name(p.name)
		assert p.name !in known
		known[p.name] = true
	}
	for p in catalog.plugins {
		assert p.requires.all(it in known)
	}
	for i, sample in fixtures.cases {
		actual := preview(catalog.plugins, Plan{ ...sample.plan, base: catalog.base })
		assert actual.problems == sample.result.problems, 'problems for case ${i}'
		assert actual.also == sample.result.also, 'companions for case ${i}'
		if actual.problems.any(it.kind == 'discovery') {
			assert actual.states.len == 0
			continue
		}
		assert actual.states.len == fixtures.default_states.len
		mut changed := []State{}
		for j, state in actual.states {
			assert state.name == fixtures.default_states[j].name
			if state != fixtures.default_states[j] { changed << state }
		}
		assert changed == sample.result.states, 'state changes for case ${i}'
	}
}

fn test_plan_boundary_protects_base_and_rejects_ambiguous_switches() ! {
	catalog := bundled()!
	for bad in ['null', '[]', '{', '{"base":[]}', '{"apply":true}', '{"plugins":[],"on":false}',
		'{"plugins":["pi.search"]}', '{"plugins":["pi.search"],"on":"false"}', '{"others":"ask"}',
		'{"on":true}', '{"plugins":["pi.search"],"on":true,"others":"other"}',
		'{"plugins":["pi.search"],"on":false,"on":true}',
		r'{"switches":{"pi.search":true,"pi.se\u0061rch":false}}', '{"switches":[]}',
		'{"required":[null]}', '{"switches":{"pi.search":0}}', '{"fileOn":"pi.search"}',
		'{"deny":["pi.misspelled"]}', '{"required":["../secret"]}', '{"fileOff":["pi.bad"]}',
		'{"deny":[' + '"pi.search",'.repeat(128) + '"pi.search"]}', ' '.repeat(65536) + '{}'] {
		if _ := read_plan(bad, catalog) {
			assert false, 'Invalid plan accepted: ' + bad[..if bad.len > 100 {
				100
			} else {
				bad.len
			}]
		}
	}
}

fn test_preview_reads_no_product_and_never_applies_a_switch() ! {
	dir := os.join_path(os.temp_dir(), 'hashish-plugins-' + rand.uuid_v4())
	os.mkdir_all(dir)!
	defer { os.rmdir_all(dir) or {} }
	inventory := report(dir, '')!.as_map()
	assert str_field(inventory, 'status') == 'inventory'
	assert field(inventory, 'states').as_array().len == 44
	assert os.ls(dir)!.len == 0
	for status, input in {
		'refused':         '{"plugins":["pi.context"],"on":true,"deny":["pi.search"]}'
		'needsCompanions': '{"plugins":["pi.coding"],"on":true,"switches":{"pi.auth":false}}'
		'consistent':      '{"plugins":["pi.search"],"on":true}'
		'namedOnly':       '{"plugins":["pi.coding"],"on":true,"switches":{"pi.auth":false},"others":"leave"}'
	} {
		path := os.join_path(dir, 'plan.json')
		os.write_file(path, input)!
		output := report(dir, 'plan.json')!.as_map()
		assert str_field(output, 'status') == status
		assert field(output, 'applied') == json2.Any(false)
		assert os.read_file(path)! == input
	}
	if _ := report(dir, '../plan.json') {
		assert false
	}
	assert report(dir, '')!.as_map() == inventory
}
