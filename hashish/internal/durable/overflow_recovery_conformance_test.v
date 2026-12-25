module durable

import hashish.internal.contracts
import json2

struct OverflowFixture {
	revision string
	cases    []OverflowDecision
}

struct OverflowDecision {
	name               string
	status             int
	overflow           bool
	compacted          bool
	enabled            bool
	keep_recent_tokens i64
	head               bool
	entries            []CompactionEntry
	cut                int
	attempt            int
	retry_enabled      bool
	max_retries        int
	state              string
	child              string
	placed             bool
	resumed            bool
	next_attempt       int
}

// Each observation is one failed request. The source supplies a classified
// signal and the exact model contributions at that request's cutoff. V
// recomputes the available cut, HTTP retry budget and routing independently.
fn test_overflow_recovery_matches_pinned_pi_requests_and_child_outcomes() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-overflow-recovery.json').to_string()
	fixture := json2.decode[OverflowFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 22
	assert !raw.contains('errorMessage')
	mut states := map[string]int{}
	mut outcomes := map[string]int{}
	mut repeated := 0
	mut placements := 0
	mut overflows := 0
	for row in fixture.cases {
		view := compaction_view(row.entries, row.head)!
		cut := compaction_select_cut(view, row.keep_recent_tokens) or { -1 }
		assert cut == row.cut, row.name
		transient := contracts.retry_http(row.status, false)
		retryable := contracts.retry_allowed(row.retry_enabled, transient, row.attempt, row.max_retries)
		action := contracts.overflow_recovery(row.overflow, row.compacted, row.enabled, cut >= 0,
			retryable)
		states[row.state]++
		if row.overflow {
			overflows++
			assert action != 2, row.name
			if row.compacted {
				// Both prior threshold and prior overflow cases would still
				// have a valid cut under the revised retention policy.
				assert row.enabled && cut >= 0 && action == 0, row.name
				repeated++
			}
		}
		match action {
			0 {
				assert row.state == 'terminal' && row.child == 'none', row.name
				assert !row.placed && !row.resumed && row.next_attempt == 0, row.name
			}
			1 {
				// The shared decision ends at eligibility. Pi starts a child.
				// Vroom requires fresh consent to share a reviewed summary.
				assert row.state == 'waiting' && row.child in ['completed', 'aborted', 'failed'], row.name
				outcomes[row.child]++
				can_resume := contracts.overflow_resume(row.child == 'completed', row.placed)
				assert can_resume == row.resumed, row.name
				assert row.next_attempt == if can_resume { row.attempt } else { 0 }, row.name
				if row.placed { placements++ }
			}
			2 {
				assert row.state == 'sleeping' && row.child == 'none', row.name
				assert !row.placed && row.resumed && row.next_attempt == row.attempt + 1, row.name
			}
			else { assert false, row.name }
		}
	}
	assert states == {'terminal': 7, 'waiting': 11, 'sleeping': 4}
	assert outcomes == {'completed': 9, 'aborted': 1, 'failed': 1}
	assert placements == 8 && repeated == 2 && overflows == 17
	assert !contracts.overflow_resume(false, true)
}
