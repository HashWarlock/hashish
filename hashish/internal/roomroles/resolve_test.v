module roomroles

import crypto.sha256
import json2
import strings
import time

struct Reference {
	revision string
	tests    []string
	runs     []Example
	hashes   []string
	groups   []GroupCheck
}

struct Example {
	own    string
	groups []string
	walk   []Step
	grants []Grant
	answer Answer
}

struct GroupCheck {
	found    bool
	manager  string
	owner    bool
	admin    bool
	member   bool
	together bool
	answer   string
}

fn test_workspace_decisions_and_group_permissions() ! {
	ref := json2.decode[Reference]($embed_file('testdata/pi-workspace-roles.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.tests.len == 41 && ref.runs.len == 44 && ref.groups.len == 96
	for run in ref.runs {
		assert decide(run.own, run.groups, run.walk, run.grants)! == run.answer
	}
	for access in ref.groups {
		assert group_access(access.found, access.manager, access.owner, access.admin,
			access.member, access.together) == access.answer
	}
	assert ref.hashes.len == 9
	mut timer := time.new_stopwatch()
	for boundary in 0 .. 3 {
		for lift in 0 .. 3 {
			assert series(boundary, lift)! == ref.hashes[boundary * 3 + lift]
		}
	}
	println('Workspace roles | 44 pinned answers, 96 group decisions and 11664 walks matched')
	println('Workspace roles | nine batches in ' + timer.elapsed().microseconds().str() + ' us')
}

fn series(boundary int, lift int) !string {
	walk := [Step{'leaf', boundary == 1}, Step{'root', boundary == 2}]
	mut rendered := strings.new_builder(40960)
	for index in 0 .. 1296 {
		mut code := index
		mut grants := []Grant{}
		for slot in 0 .. 4 {
			level := code % 6
			code /= 6
			elevated := slot >= 2 && lift == slot - 1
			if level == 0 && !elevated { continue }
			grants << Grant{
				at:       walk[slot / 2].at
				party:    if slot % 2 == 0 { 'p' } else { 'g' }
				role:     if level == 0 { 'none' } else { ranks[level - 1] }
				extras:   if level == 0 { []string{} } else { ['x' + slot.str(), 'same'] }
				elevated: elevated
			}
		}
		a := decide('p', ['g'], walk, grants)!
		rendered.writeln([a.role, a.at, a.party, a.extras.join(',')].join('|'))
	}
	return sha256.hexhash(rendered.str())
}

fn test_incomplete_ambiguous_and_bad_input_is_refused() ! {
	path := [Step{ at: 'root' }]
	row := Grant{ at: 'root', party: 'p', role: 'viewer' }
	if _ := decide('p', [], [], [row]) {
		assert false
	}
	if _ := decide('p', ['p'], path, [row]) {
		assert false
	}
	if _ := decide('p', [], path, [row, row]) {
		assert false
	}
	if _ := decide('p', [], [path[0], path[0]], [row]) {
		assert false
	}
	if _ := decide('p', [], path, [Grant{ ...row, role: 'root' }]) {
		assert false
	}
	if _ := decide('p', [], path, [Grant{ ...row, extras: ['x', 'x'] }]) {
		assert false
	}
	if _ := decide('p', [], path, [Grant{ ...row, party: 'g\x00p' }]) {
		assert false
	}
	assert group_access(true, 'unknown', true, true, true, true) == 'none'
}
