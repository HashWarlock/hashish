module pluginworker

import json2
import os
import rand

struct OriginFixture {
	revision string
	sources  []string
	cases    []OriginCase
}

struct OriginCase {
	own       bool
	listed    bool
	rules     []string
	decisions []bool
}

fn place_key(root string, value string) string {
	if !value.starts_with('dir:') { return value }
	return 'dir:' + os.join_path(root, value[4..].replace('/', os.path_separator))
}

fn test_source_policy_matches_pinned_roam_decisions() ! {
	root := os.join_path(os.real_path(os.temp_dir()), 'vroom-plugin-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	for dir in ['plugins', 'plugins2', os.join_path('plugins', 'release')] {
		os.mkdir(os.join_path(root, dir), mode: 0o700)!
	}
	raw := $embed_file('testdata/origins.json').to_string()
	fixture := json2.decode[OriginFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.sources.len == 20 && fixture.cases.len == 24
	for scenario in fixture.cases {
		assert scenario.decisions.len == fixture.sources.len
		rules := scenario.rules.map(place_key(root, it))
		for i, source in fixture.sources {
			unset := OriginPolicy{ source: place_key(root, source), own_folders: scenario.own }
			policy := if scenario.listed { OriginPolicy{ ...unset, allow: rules } } else { unset }
			assert policy.admits() == scenario.decisions[i], source + ' ' + scenario.rules.str()
		}
	}
	$if !windows {
		link := os.join_path(root, 'plugins', 'via-link')
		os.symlink(os.join_path(root, 'plugins2'), link)!
		assert !OriginPolicy{ source: 'dir:' + link, allow: ['dir:' + root] }.admits()
	}
}

fn test_invalid_origins_fail_before_grant_construction() ! {
	principal := 'sha256:' + '3'.repeat(64)
	room := '3b385249-9a25-411b-bd4d-2bfa341756bc'
	spec := Spec{ name: 'ext.release', digest: 'sha256:' + '1'.repeat(64), members: ['read'] }
	for key in ['', 'git:', 'git::22/a', 'git:forge:0001/a', 'git:host:0/a', 'git:forge:65536/a',
		'git:forge/team/..', 'git:forge/./item', 'git:forge/secret?token', 'git:user@host/item',
		'git:forge/team//item', 'git:Forge/ab', 'dir:../plugins', 'npm:*/x', 'npm:--', 'npm:@bad',
		'npm:@owner/', 'npm:a/b', 'npm:tool@1', 'npm:tool\n', 'npm:\x00', 'npm:' + 'a'.repeat(1021)] {
		policy := OriginPolicy{ source: key }
		assert !policy.admits(), key
		if _ := host_binding(policy, principal, 'billing', room, spec) {
			assert false
		} else {
			assert err.msg() == unavailable
		}
	}
	good := OriginPolicy{ source: 'npm:@acme/plugin', allow: ['npm:@acme/*'] }
	assert good.admits()
	assert !OriginPolicy{ ...good, allow: ['npm:@acme/*', 'git:missing'] }.admits()
	assert !OriginPolicy{ ...good, allow: []string{len: 65, init: 'npm:@acme/*'} }.admits()
	key := host_binding(good, principal, 'billing', room, spec)!
	other := OriginPolicy{ ...good, source: 'npm:@acme/other' }
	assert key != host_binding(other, principal, 'billing', room, spec)!
	assert key != binding(principal, 'billing', room, spec)!
	assert !part_matches('ab*bc', 'abc')
	assert part_matches('a***b*c', 'aabc')
}
