module durable

import hashish.internal.model { field, sha }
import json2
import os
import rand

struct PressureFixture {
	revision string
	cases    []PressureCase
}

struct PressureCase {
	name             string
	messages         []string
	prompt           string
	previous_summary string
	context_window   i64
	policy           CompactionPolicy
	status           string
	history_tokens   i64
	prompt_tokens    i64
	estimated_tokens i64
	through          int
	previous_through int
	total            int
	phase            string
	child            string
	appended         bool
}

fn pressure_case_append(root string, id string, actor string, revision int, text string) ! {
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  revision
		'action':    'message'
		'message':   text
	})!
}

fn check_pressure_case(root string, actor string, row PressureCase) ! {
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     row.name
	})!
	mut revision := 1
	for i, text in row.messages {
		pressure_case_append(root, id, actor, revision, text)!
		revision++
		if i == 1 && row.previous_summary != '' {
			plan := summary_plan(root, 'shop', id, revision, 1)!.as_map()
			assert field(plan, 'through').int() == row.previous_through
			compact(root, 'shop', actor, {
				'id':               json2.Any(id)
				'requestId':        rand.uuid_v4()
				'revision':         revision
				'action':           'compact'
				'message':          row.previous_summary
				'hash':             field(plan, 'hash')
				'keepRecentTokens': 1
			}, fn () ! {})!
			revision++
		}
	}
	got := context_pressure(root, 'shop', id, revision, row.prompt, row.context_window, row.policy)!
	assert got.status == row.status, row.name
	assert got.history_tokens == row.history_tokens, row.name
	assert got.prompt_tokens == row.prompt_tokens, row.name
	assert got.estimated_tokens == row.estimated_tokens, row.name
	assert got.through == row.through && got.previous_through == row.previous_through, row.name
	assert got.total == row.total && got.total == row.messages.len, row.name
	assert got.through < got.total
	// Pi holds back its planned system section when a child must finish
	// before the request. Vroom reports that decision without a write.
	assert row.appended == (got.status != 'blocking')
	assert row.phase == if got.status == 'blocking' { 'prepare' } else { 'request' }
	assert row.child == match got.status {
		'blocking' { 'task' }
		'background' { 'conversation' }
		else { 'none' }
	}
	assert watch(root, 'shop', id, revision, 1)!.len == 0
	// New history cannot affect a pending turn pinned to this revision.
	pressure_case_append(root, id, actor, revision, 'Later discussion'.repeat(8))!
	again := context_pressure(root, 'shop', id, revision, row.prompt, row.context_window, row.policy)!
	assert got == again, row.name
}

fn test_generation_pressure_matches_pinned_prepare_decisions() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-pressure.json').to_string()
	fixture := json2.decode[PressureFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 25
	root := os.join_path(os.temp_dir(), 'pressure-cases-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'editor@' + sha('context pressure reviewer')
	mut counts := map[string]int{}
	mut no_cut := 0
	mut updates := 0
	for row in fixture.cases {
		check_pressure_case(root, actor, row)!
		counts[row.status]++
		if row.previous_summary != '' { updates++ }
		if row.through == row.previous_through {
			assert row.status == 'ready'
			assert row.estimated_tokens > row.context_window - row.policy.reserve_tokens
			no_cut++
		}
	}
	assert counts == {'ready': 10, 'background': 9, 'blocking': 6}
	assert no_cut == 4 && updates == 5
}
