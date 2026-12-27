module pluginworker

import hashish.internal.contracts
import json2

// Test outputs from the reviewed code at the pin. See docs/vroom/PI-LICENSE.
struct RolloutHistory {
	revision    string
	projections [][]int
	timeline    []RolloutRow
}

struct RolloutRow {
	version  string
	status   string
	decision string
	active   string
}

fn test_rollout_matches_pinned_delivery_and_failed_apply_history() ! {
	raw := $embed_file('testdata/rollout.json').to_string()
	ref := json2.decode[RolloutHistory](raw, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.projections.len == 104
	for row in ref.projections {
		assert row.len == 5
		// 0 reloaded, 1 stopped, 2 plugin failed, 3 host failed, 4
		// unrelated plugin failed. -1 denotes a step with no hosts.
		got := contracts.rollout_delivered(row[0] == 1, row[1] == 1, 3 in row[2..4], 2 in row[2..4])
		assert got == (row[4] == 1), row.str()
	}
	assert ref.timeline.len == 8
	mut revision := 0
	mut active := ''
	for step in ref.timeline {
		all := contracts.rollout_delivered(true, step.status != 'build', step.status == 'host',
			step.status == 'plugin')
		next := contracts.rollout_revision(revision, 2, 2, all, false, active == step.version)
		decision := if next < 0 {
			'failed'
		} else if next == revision {
			'same'
		} else {
			'applied'
		}
		assert decision == step.decision
		if next > revision {
			revision = next
			active = step.version
		}
		assert active == step.active
	}
	assert revision == 4
}

fn test_rollout_rejects_invalid_groups_and_revisions() {
	for n in [-1, 0, 9, 2147483647] {
		assert contracts.rollout_revision(1, n, n, true, false, false) == -1
		assert !contracts.rollout_call(1, n, 0, false, false, false)
	}
	assert contracts.rollout_revision(2147483647 - 1, 8, 8, true, false, false) == 2147483647
	assert contracts.rollout_revision(2147483647, 8, 8, true, false, false) == -1
	assert contracts.rollout_revision(0, 2, 2, true, false, true) == -1
	assert !contracts.rollout_call(2, 2, 2, false, false, false)
	assert !contracts.rollout_call(2, 2, -1, false, false, false)
	assert !contracts.rollout_begin(2, 1, 0, false, false)
	assert !contracts.rollout_begin(2, 2, 0, false, true)
}
