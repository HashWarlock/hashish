module roomroster

import hashish.internal.auth
import hashish.internal.contracts
import hashish.internal.model { digest, parse_json, strings_any }
import hashish.internal.storage { RosterGroup, RosterPerson }
import json2

struct Fixture {
	revision string
	cases    []Case
}

struct Case {
	name     string
	members  string
	groups   string
	people   []RosterPerson
	teams    []RosterGroup
	stage    int
	delay    int
	reported bool
}

fn test_roster_matches_pinned_pi_schema_reader_and_refresh_loop() ! {
	raw := $embed_file('testdata/pi-roster.json').to_string()
	fixture := json2.decode[Fixture](raw, strict:true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 19
	issuer := 'https://issuer.invalid'
	owner := auth.Identity{issuer, 'owner'}.principal()!
	source := digest(strings_any([issuer,'org']))
	mut failures := 0
	for sample in fixture.cases {
		mut valid := true
		members := read_members(issuer, owner, parse_json(sample.members)!.as_map()) or {
			valid = false
			Members{}
		}
		mut groups_ok := valid && members.valid
		teams := read_groups(source, members, parse_json(sample.groups)!.as_map()) or {
			groups_ok = false
			[]RosterGroup{}
		}
		stage := contracts.roster_apply(true, true, valid, members.valid, groups_ok)
		assert stage == sample.stage, sample.name
		assert members.people.len == sample.people.len, sample.name
		for i, person in sample.people {
			assert members.people[i].user == auth.Identity{issuer, person.user}.principal()!
			assert members.people[i].name == person.name
		}
		assert teams.len == sample.teams.len, sample.name
		for i, team in sample.teams {
			assert teams[i].id == digest(strings_any([source,team.id]))
			assert teams[i].name == team.name
			assert teams[i].members.len == team.members.len
			for j, id in team.members {
				assert teams[i].members[j] == auth.Identity{issuer,id}.principal()!
			}
		}
		assert contracts.roster_next(stage == 2) == sample.delay
		assert contracts.roster_report(stage != 2, failures) == sample.reported
		if stage == 2 { failures = 0 } else if failures < 2 { failures++ }
	}
}

fn test_directory_rejects_ambiguous_rosters_and_normalizes_duplicate_edges() ! {
	issuer := 'https://one.invalid'
	owner := auth.Identity{issuer,'owner'}.principal()!
	other := auth.Identity{'https://two.invalid','bob'}.principal()!
	for text in ['{}','{"ok":false,"members":[]}','{"ok":"true","members":[]}',
		'{"ok":true,"members":[1]}','{"ok":true,"members":[{"user_id":"u","email":"x","display_name":null}]}',
		'{"ok":true,"members":[{"user_id":"u","email":"x","display_name":"unsafe\\u001b[1m"}]}'] {
		if _ := read_members(issuer, owner, parse_json(text)!.as_map()) { assert false, text }
	}
	sample := '{"ok":true,"members":[{"user_id":"bob","email":"x","groups":[{"id":"one"},{"id":"one"}]}]}'
	list := read_members(issuer, owner, parse_json(sample)!.as_map())!
	assert list.valid && list.links['one'].len == 1 && list.people[0].user != other
	assert name_for('🙂'.repeat(101), true)! == '🙂'.repeat(100)
	assert !contracts.roster_limits(2049,0,0)
	assert !contracts.roster_limits(0,1025,0)
	assert !contracts.roster_limits(0,0,8193)
}
