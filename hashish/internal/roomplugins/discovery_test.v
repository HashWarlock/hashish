module roomplugins

import json2
import os
import time

struct DiscoveryCases {
	revision  string
	groups    []FolderCase
	manifests []ManifestCase
	makers    []MakerCase
}

struct FolderCase {
	folders  []Folder
	verdicts []Verdict
}

struct ManifestCase {
	text     string
	shipped  bool
	expected Manifest
}

struct MakerCase {
	text     string
	expected Maker
}

fn test_reference_discovery() ! {
	actual := bundled()!
	input := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-discovery.json').to_string()
	fixtures := json2.decode[DiscoveryCases](input, strict: true)!
	assert actual.revision == fixtures.revision
	assert fixtures.manifests.len >= 139
	assert fixtures.makers.len >= 108
	assert fixtures.groups.len >= 50
	mut shipped := map[string]bool{}
	for i, fixture in fixtures.manifests {
		got := read_manifest(fixture.text, fixture.shipped)
		assert got.problem == fixture.expected.problem, 'manifest ${i}'
		assert got.name == fixture.expected.name, 'claim ${i}'
		if got.problem == '' {
			assert got == fixture.expected, 'manifest fields ${i}'
			if fixture.shipped { shipped[got.name] = true }
		}
	}
	assert actual.plugins.all(it.name in shipped)
	for i, fixture in fixtures.makers {
		assert maker_name(fixture.text) == fixture.expected, 'maker ${i}'
	}
	for i, group in fixtures.groups {
		assert judge_folders(group.folders.map(observe(it)), map[int]int{}) == group.verdicts, 'group ${i}'
	}
	check_shipped_discovery(actual, fixtures)
}

struct DiscoveryMeasurements {
	revision string
	claims   []string
	bytes    int
	ns       []i64
}

// The first entries are the shipped inputs in catalog order. Only
// translations has no maker. Keep setup and every assertion outside timing.
fn check_shipped_discovery(catalog Catalog, fixtures DiscoveryCases) {
	assert catalog.plugins.len == 44
	mut folders := []Folder{cap: catalog.plugins.len}
	mut maker_index := 0
	mut bytes := 0
	for i, plugin in catalog.plugins {
		manifest := fixtures.manifests[i]
		assert manifest.shipped && manifest.expected.name == plugin.name
		missing := plugin.name == 'pi.translations'
		mut maker := ''
		if !missing {
			sample := fixtures.makers[maker_index]
			assert sample.expected.name == plugin.name
			maker = sample.text
			maker_index++
		}
		bytes += manifest.text.len + maker.len
		folders << Folder{
			name:          plugin.name.trim_string_left('pi.')
			layer:         'shipped'
			layout:        'folder'
			manifest:      manifest.text
			maker:         maker
			maker_problem: if missing { 'missing' } else { '' }
		}
	}
	assert maker_index == 43
	claims := catalog.plugins.map(it.name)
	hidden := map[int]int{}
	measure := os.getenv('HASHISH_DISCOVERY_BENCH') == '1'
	rounds := if measure { 110 } else { 1 }
	mut ns := []i64{cap: 100}
	for i in 0 .. rounds {
		timer := time.new_stopwatch()
		verdicts := judge_folders(folders.map(observe(it)), hidden)
		elapsed := timer.elapsed().nanoseconds()
		if i >= 10 { ns << elapsed }
		assert verdicts.len == claims.len
		for j, verdict in verdicts {
			assert verdict.claim == claims[j] && verdict.kind == 'chosen'
		}
	}
	if measure {
		println(json2.encode(DiscoveryMeasurements{catalog.revision, claims, bytes, ns}))
	}
}
